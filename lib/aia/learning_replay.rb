# frozen_string_literal: true

# lib/aia/learning_replay.rb
#
# Puts learnings into robots without writing them back to the store and
# without any per-learning output (LearningRecorder.quietly):
#
#   .load     -- the stored learnings, into every robot of a newly built
#                client (the chief, a multi-model roster) or a new recruit.
#                A /spawn specialist is taught its chief's learnings (the
#                saved ones and those taught this session; see
#                SpawnHandler). Throwaway robots (the decompose and
#                orchestrate probes, verifiers, the foreman, the /compact
#                summarizer) are built elsewhere and get none.
#   .capture / .restore
#             -- each robot's live learnings, including those taught this
#                session and never saved, carried by robot name from a
#                client to the client that replaces it (/model, RobotSync).

require_relative 'learning_recorder'
require_relative 'history_transfer'
require_relative 'participants'
require_relative 'learning_text'

module AIA
  module LearningReplay
    module_function

    # Teach +texts+ (normalized, see LearningText) to each robot, quietly.
    #
    # @param robots [Array<RobotLab::Robot>]
    # @param texts [Array<String>]
    def teach(robots, texts)
      texts = texts.map { LearningText.normalize(it) }.reject(&:empty?)
      return if texts.empty?

      LearningRecorder.quietly do
        robots.each { |robot| texts.each { robot.learn(it) } if robot.respond_to?(:learn) }
      end
    end

    # Load the stored learnings into every robot of +runnable+.
    #
    # @param runnable [RobotLab::Robot, RobotLab::Network]
    # @param texts [Array<String>] the stored learnings
    # @return [RobotLab::Robot, RobotLab::Network] runnable
    def load(runnable, texts = Learnings.stored)
      teach(Participants.configured(runnable), texts)
      runnable
    end

    # Each robot's learnings, by robot name.
    #
    # @param runnable [RobotLab::Robot, RobotLab::Network, nil]
    # @return [Hash{String => Array<String>}]
    def capture(runnable)
      return {} unless runnable

      HistoryTransfer.recipients(runnable).each_with_object({}) do |robot, found|
        learned = robot.respond_to?(:learnings) ? Array(robot.learnings) : []
        found[robot.name.to_s] = learned.dup unless learned.empty?
      end
    end

    # Teach each robot of +runnable+ the learnings captured from the robot
    # of the same name, leaving out +except+.
    #
    # @param runnable [RobotLab::Robot, RobotLab::Network]
    # @param captured [Hash{String => Array<String>}] from .capture
    # @param except [Array<String>] learnings not to carry over
    # @return [RobotLab::Robot, RobotLab::Network] runnable
    def restore(runnable, captured, except: [])
      HistoryTransfer.recipients(runnable).each do |robot|
        teach([robot], Array(captured[robot.name.to_s]) - except)
      end
      runnable
    end
  end
end
