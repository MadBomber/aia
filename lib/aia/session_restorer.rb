# frozen_string_literal: true

# lib/aia/session_restorer.rb
#
# Stateless restore of a saved session onto a freshly built robot or crew.
#
# The fresh robots keep their own system prompts (the current role, skills
# and config win); only the saved non-system messages are put back, through
# Robot#replace_messages. Robots are matched by the name the crew
# knows them by (see robots_of). A saved robot that now
# runs a different model or provider gets only its user/assistant text
# turns, because tool-call formats differ between providers. Crewmates added
# with /add_recruit are recruited again through Crew.recruit with their saved
# model and role.

require_relative 'session_serializer'

module AIA
  module SessionRestorer
    # +restored+ is the number of messages put back; +notes+ are one-line
    # remarks for the user (model changes, robots that could not be matched).
    Result = Data.define(:restored, :notes)

    module_function

    # The robots of a runnable under the names the session knows them by,
    # the same keys /checkpoint uses: the network's member names (the robot
    # name in a crew, the model id in a multi-model network), or the robot's
    # own name for a lone robot.
    #
    # @param runnable [RobotLab::Robot, RobotLab::Network]
    # @return [Hash{String => RobotLab::Robot}]
    def robots_of(runnable)
      return runnable.robots.transform_keys(&:to_s) if network?(runnable)

      { runnable.name.to_s => runnable }
    end

    # The names of the robots the runnable was built with. A crewmate added
    # later (/add_recruit) joins the network's robots but not its tasks.
    #
    # @param runnable [RobotLab::Robot, RobotLab::Network]
    # @return [Array<String>]
    def roster_names(runnable)
      return robots_of(runnable).keys unless network?(runnable)

      Array(runnable.to_h[:tasks]).map(&:to_s)
    end

    # @return [Boolean]
    def network?(runnable)
      runnable.respond_to?(:network?) && runnable.network?
    end

    # @param runnable [RobotLab::Robot, RobotLab::Network]
    # @param data [Hash] a loaded session (SessionStore#load)
    # @param recruiter [#recruit] adds a crewmate to the running crew (AIA::Crew)
    # @return [Result]
    def restore(runnable, data, recruiter: Crew)
      robots = robots_of(runnable)
      notes  = []
      restored = Hash(data['robots']).sum do |name, entry|
        robot = robots[name] || recruit(name, entry, recruiter, notes)
        robot ? restore_robot(robot, entry, notes) : 0
      end
      Result.new(restored: restored, notes: notes)
    end

    # Put one saved entry's messages back on +robot+, behind its own system prompt.
    #
    # @return [Integer] messages restored
    def restore_robot(robot, entry, notes)
      text_only = model_changed?(entry, robot)
      notes << model_note(robot, entry) if text_only
      messages = SessionSerializer.messages_from_a(entry['messages'], text_only: text_only)
      robot.replace_messages(SessionSerializer.system_messages(robot) + messages)
      messages.size
    end

    # Whether +robot+ runs a different model, or a different provider when
    # both are known, than the one the entry was saved with.
    #
    # @return [Boolean]
    def model_changed?(entry, robot)
      return true unless entry['model'].to_s == robot.model.to_s

      saved   = entry['provider'].to_s
      current = robot.provider.to_s
      !saved.empty? && !current.empty? && saved != current
    end

    # @return [String]
    def model_note(robot, entry)
      "Note: #{robot.name} was saved on #{entry['model']} and now runs #{robot.model}; " \
        "restored its text turns only (tool calls left out)."
    end

    # Recruit a saved crewmate again, or note why its messages were skipped.
    #
    # @return [RobotLab::Robot, nil]
    def recruit(name, entry, recruiter, notes)
      unless entry['recruit']
        notes << "Note: saved robot #{name} is not in this session; its messages were not restored."
        return nil
      end

      recruiter.recruit(name: name, model: entry['model'], provider: entry['provider'],
                        system_prompt: entry['system_prompt'])
    rescue AIA::Error => e
      notes << "Note: could not restore crewmate #{name}: #{e.message}"
      nil
    end

    # Load the saved /checkpoint entries into ContextDirectives.
    #
    # @param directives [AIA::ContextDirectives, nil]
    # @param data [Hash] a loaded session
    # @param runnable [RobotLab::Robot, RobotLab::Network]
    # :reek:FeatureEnvy -- fills the directive's three checkpoint fields from the session
    def restore_checkpoints(directives, data, runnable)
      return unless directives

      robots  = robots_of(runnable)
      entries = Hash(data['robots'])
      changed = ->(name) { entries.key?(name) && model_changed?(entries[name], robots[name]) }
      store   = SessionSerializer.checkpoints_from_h(data['checkpoints'], robots, changed)
      last    = data['last_checkpoint']

      directives.checkpoint_store     = store
      directives.checkpoint_counter   = data['checkpoint_counter'].to_i
      directives.last_checkpoint_name = store.key?(last) ? last : nil
    end
  end
end
