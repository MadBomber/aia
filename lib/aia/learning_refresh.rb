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

require_relative 'learning_replay'
require_relative 'learnings_block'

module AIA
  class LearningRefresh
    # client: the new crew; lost: recruits that could not be recruited again.
    Result = Data.define(:client, :lost)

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
    def call(config, client, forget:)
      old     = HistoryTransfer.recipients(client)
      learned = LearningReplay.capture(client)
      fresh   = @factory.rebuild(config, history_mode: :clean, forget: forget)
      AIA.client = fresh
      lost = recruit_again(old, fresh, learned, forget)
      carry_conversations(old, AIA.client)
      Result.new(client: AIA.client, lost: lost)
    end

    # Recruit the robots of +old+ that the rebuild did not bring back.
    #
    # @return [Array<String>] names that could not be recruited again
    def recruit_again(old, fresh, learned, forget)
      present = HistoryTransfer.recipients(fresh).map { it.name.to_s }
      old.reject { present.include?(it.name.to_s) }.filter_map { recruit(it, learned, forget) }
    end

    # Recruit +robot+ again with its learnings, less +forget+.
    #
    # @return [String, nil] its name when it could not be recruited
    def recruit(robot, learned, forget)
      LearningReplay.restore(@crew.recruit(self.class.recruit_spec(robot)), learned, except: forget)
      nil
    rescue CrewError
      robot.name.to_s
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
