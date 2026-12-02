# frozen_string_literal: true

# lib/aia/learning_refresh.rb
#
# Takes a forgotten learning out of the running crew. robot_lab 0.6 offers
# Robot#learn and a read-only Robot#learnings, but no public way to remove a
# learning from a live robot, so /forget rebuilds the crew the way /model
# does (RobotFactory.rebuild, which carries each robot's learnings over,
# here leaving out the forgotten ones) and carries everything else over
# unchanged, without any request to a model:
#
#   * each robot's whole conversation, tool traffic included, through
#     Robot#replace_messages (as /restore does), matched by robot name,
#     with the learnings block robot_lab put in front of each user message
#     taken off (LearningsBlock), so the forgotten learning is not still
#     there in earlier messages; the next message gets the current ones;
#   * the recruits, recruited again (Crew.recruit) with the same model,
#     provider and role, then given their learnings and conversation.
#
# What does not carry over is what a rebuild always resets: token totals
# and the token/cost budgets start again from zero.
#
# The new crew is put in place (AIA.client) only once it is complete, so a
# rebuild or carry-over that fails leaves the running crew as it was. The
# forgotten learnings are still saved while the new crew is built
# (/forget removes them from the store afterwards); Learnings.without keeps
# them out of the robots built here. A recruit that cannot be recruited
# again is left out and named in Result#lost.

require_relative 'learning_replay'
require_relative 'learnings_block'

module AIA
  class LearningRefresh
    # client: the new crew; lost: "NAME (reason)" for each recruit that
    # could not be recruited again.
    Result = Data.define(:client, :lost)

    # The rebuild or a carry-over failed; the running crew is unchanged.
    class Failed < Error; end

    # @param factory [#rebuild] builds the new crew
    # @param crew [#recruit] recruits into AIA.client
    def initialize(factory: RobotFactory, crew: Crew)
      @factory = factory
      @crew    = crew
    end

    # @param config [AIA::Config]
    # @param client [RobotLab::Robot, RobotLab::Network] the running crew
    # @param forget [Array<String>] the learnings to take out
    # @return [Result]
    # @raise [Failed] when the rebuild or a carry-over fails; the running
    #   crew is left in place
    def call(config, client, forget:)
      old     = HistoryTransfer.recipients(client)
      learned = LearningReplay.capture(client)
      fresh, lost = Learnings.without(forget) { built(config, old, learned, forget) }
      AIA.client = fresh
      Result.new(client: fresh, lost: lost)
    end

    # The rebuilt crew, with the conversations and recruits carried over,
    # and the recruits that could not be.
    #
    # @return [Array(RobotLab::Network, Array<String>)]
    def built(config, old, learned, forget)
      fresh = @factory.rebuild(config, history_mode: :clean, forget: forget)
      carry_conversations(old, fresh)
      [fresh, recruit_again(old, fresh, learned, forget)]
    rescue StandardError => e
      raise Failed, "rebuilding the crew failed (#{e.message})"
    end

    # Recruit into +fresh+ the robots of +old+ that the rebuild did not
    # bring back, each with its learnings (less +forget+) and conversation.
    #
    # @return [Array<String>] "NAME (reason)" for each that could not be
    def recruit_again(old, fresh, learned, forget)
      present = HistoryTransfer.recipients(fresh).map { it.name.to_s }
      old.reject { present.include?(it.name.to_s) }.filter_map { recruit(it, fresh, learned, forget) }
    end

    # Recruit +robot+ again into +fresh+.
    #
    # @return [String, nil] "NAME (reason)" when it could not be recruited
    def recruit(robot, fresh, learned, forget)
      recruit = @crew.recruit(self.class.recruit_spec(robot), fresh)
      LearningReplay.restore(recruit, learned, except: forget)
      carry(robot, recruit)
      nil
    rescue StandardError => e
      "#{robot.name} (#{e.message})"
    end

    # Give each robot of +client+ the conversation of the old robot of the
    # same name.
    def carry_conversations(old, client)
      by_name = old.to_h { [it.name.to_s, it] }
      HistoryTransfer.recipients(client).each { carry(by_name[it.name.to_s], it) }
    end

    # Replace +robot+'s conversation with +source+'s, without learnings blocks.
    def carry(source, robot)
      return unless source.respond_to?(:messages)

      robot.replace_messages(Array(source.messages).map { LearningsBlock.strip_message(it) })
    end

    # A Crew.recruit spec that rebuilds +robot+: same name, model, provider
    # and system prompt (which already holds any skills it was given).
    #
    # @param robot [RobotLab::Robot]
    # @return [Hash]
    def self.recruit_spec(robot)
      { name: robot.name.to_s, model: robot.model, provider: robot.provider, system_prompt: robot.system_prompt }
    end
  end
end
