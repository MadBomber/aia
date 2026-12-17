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
# turns, carried over the way HistoryTransfer.carry_turns does after a
# /model switch, because tool-call formats differ between providers.
# Crewmates added with /add_recruit are recruited again through Crew.recruit
# with their saved model and role. Each robot is taught its session-only
# learnings again, quietly (they are not written to the LearningStore). The
# robot guards (robot: settings) are never read from the file: the fresh
# robots were built from the current config. A restored conversation that
# ends in an unfinished tool round (saved after a tool-call limit stopped
# the robot) is repaired with ToolRoundRepair, so the robot accepts the next
# request.

require_relative 'session_serializer'
require_relative 'session_checkpoints'
require_relative 'history_transfer'
require_relative 'learning_replay'
require_relative 'errors'
require_relative 'compaction_summarizer'
require_relative 'prompt_decomposer'
require_relative 'tool_round_repair'

module AIA
  # :reek:DataClump -- the steps of restoring one robot share (robot, its saved entry, the notes)
  module SessionRestorer
    # +restored+ is the number of messages put back; +notes+ are one-line
    # remarks for the user (model changes, robots that could not be matched).
    # +kept+ holds the saved entries of robots that could not be restored
    # (by name), so the recorder writes them back unchanged, messages and
    # session-only learnings included, instead of dropping them.
    Result = Data.define(:restored, :notes, :kept)

    # Robots aia builds for one job and never makes session members: the
    # /compact summarizer and the --decompose probe. They live outside the
    # client, as do the --verify networks; this keeps one from being saved
    # should it ever join it.
    THROWAWAY_NAMES = [CompactionSummarizer::NAME, PromptDecomposer::PROBE_NAME].freeze

    module_function

    # The robots of a runnable under the names the session knows them by,
    # the same keys /checkpoint uses: the network's member names (the robot
    # name in a crew, the model id in a multi-model network), or the robot's
    # own name for a lone robot.
    #
    # @param runnable [RobotLab::Robot, RobotLab::Network]
    # @return [Hash{String => RobotLab::Robot}]
    def robots_of(runnable)
      members = network?(runnable) ? runnable.robots.transform_keys(&:to_s) : { runnable.name.to_s => runnable }
      members.except(*THROWAWAY_NAMES)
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
      kept   = {}
      restored = Hash(data['robots']).sum do |name, entry|
        robot = robots[name] || recruit(name, entry, recruiter, notes, runnable)
        kept[name] = entry unless robot
        robot ? restore_robot(robot, entry, notes) : 0
      end
      Result.new(restored: restored, notes: notes, kept: kept)
    end

    # Put one saved entry's messages back on +robot+, behind its own system prompt.
    #
    # @return [Integer] messages restored
    def restore_robot(robot, entry, notes)
      model_changed?(entry, robot) ? carry_text(robot, entry, notes) : restore_full(robot, entry, notes)
      teach_learnings(robot, entry['learnings'])
      Array(robot.messages).count { it.role != :system }
    end

    # Put every saved message back, behind the robot's own system prompt,
    # and repair an unfinished tool round.
    def restore_full(robot, entry, notes)
      robot.replace_messages(SessionSerializer.system_messages(robot) + SessionSerializer.messages_from_a(entry['messages']))
      repair(robot, notes)
    end

    # Carry the entry's text turns to a robot that now runs another model.
    def carry_text(robot, entry, notes)
      turns   = SessionSerializer.text_turns(SessionSerializer.messages_from_a(entry['messages']))
      carried = HistoryTransfer.carry_turns(robot, turns)
      notes << model_note(robot, entry, carried) if carried
    end

    # Drop an unfinished tool round the saved conversation ended in, as
    # GuardMonitor does after a tool-call limit, and say so.
    def repair(robot, notes)
      outcome = ToolRoundRepair.repair!(robot)
      return if outcome == :intact

      notes << "Note: #{robot.name}'s saved conversation ended in an unfinished tool round; " \
               "#{outcome == :cleared ? 'its conversation was cleared' : 'that last request was dropped'}."
    end

    # Teach +robot+ the saved session-only learnings it does not have yet,
    # without writing them to the LearningStore.
    def teach_learnings(robot, saved)
      known = SessionSerializer.normalized_learnings(robot.respond_to?(:learnings) ? robot.learnings : [])
      LearningReplay.teach([robot], SessionSerializer.normalized_learnings(saved) - known)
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
    def model_note(robot, entry, carried)
      "Note: #{robot.name} was saved on #{entry['model']} and now runs #{robot.model}; " \
        "#{HistoryTransfer.carried_note(carried)}"
    end

    # Recruit a saved crewmate again into +runnable+, or note why its
    # messages were skipped.
    #
    # @return [RobotLab::Robot, nil]
    # :reek:LongParameterList -- the saved entry, where to recruit it, and where to note a failure
    def recruit(name, entry, recruiter, notes, runnable)
      unless entry['recruit']
        notes << "Note: saved robot #{name} is not in this session; its messages were not restored (they stay in the session file)."
        return nil
      end

      recruit_into(recruiter, recruit_spec(name, entry), runnable)
    rescue StandardError => e # a missing model or API key raises RubyLLM errors, not AIA::Error
      notes << "Note: could not restore crewmate #{name} (kept in the session file): #{e.message.lines.first.to_s.strip}"
      nil
    end

    # @return [Hash] Crew.recruit's spec for a saved crewmate
    def recruit_spec(name, entry)
      { name: name, model: entry['model'], provider: entry['provider'], system_prompt: entry['system_prompt'] }
    end

    # Recruit into +runnable+ when it is a crew; otherwise let the recruiter
    # say that there is no crew.
    def recruit_into(recruiter, spec, runnable)
      runnable.respond_to?(:add_robot) ? recruiter.recruit(spec, runnable) : recruiter.recruit(spec)
    end

    # Load the saved /checkpoint entries into ContextDirectives, in saved
    # order, numbered 1..n across every checkpoint in the file (also those
    # that hold only robots that were not restored, which SessionKept keeps).
    #
    # @param directives [AIA::ContextDirectives, nil]
    # @param data [Hash] a loaded session
    # @param runnable [RobotLab::Robot, RobotLab::Network]
    # @return [Hash{String => Integer}] every saved checkpoint's new sequence number
    # :reek:FeatureEnvy -- fills the directive's checkpoint fields from the session
    def restore_checkpoints(directives, data, runnable)
      numbers = SessionCheckpoints.numbering(data['checkpoints'])
      return numbers unless directives

      store = SessionCheckpoints.renumber(saved_checkpoints(data, robots_of(runnable)), numbers)
      directives.checkpoint_store     = store
      directives.checkpoint_sequence  = numbers.size
      directives.checkpoint_counter   = data['checkpoint_counter'].to_i
      directives.last_checkpoint_name = store.key?(data['last_checkpoint']) ? data['last_checkpoint'] : nil
      numbers
    end

    # The session's checkpoints rebuilt for +robots+.
    #
    # @return [Hash{String => Hash}]
    def saved_checkpoints(data, robots)
      entries = Hash(data['robots'])
      changed = ->(name) { entries.key?(name) && model_changed?(entries[name], robots[name]) }
      SessionCheckpoints.from_h(data['checkpoints'], robots, changed, entries)
    end
  end
end
