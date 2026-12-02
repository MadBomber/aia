# frozen_string_literal: true

# lib/aia/learning_targets.rb
#
# Which robots a /learn is for. The text may open with @mentions, as a chat
# message can: /learn @alice TEXT teaches Alice, /learn @crew TEXT teaches
# every crew member, and /learn TEXT teaches the chief.

require_relative 'history_transfer'

module AIA
  module LearningTargets
    # robots: the robots to teach; unknown: @names that match no robot.
    Found = Data.define(:robots, :unknown)

    module_function

    # Split /learn's words into the leading @mentions and the text.
    #
    # @param words [Array<String>]
    # @return [Array(Array<String>, String)] mention names (without @) and the text
    def split(words)
      words   = Array(words).map(&:to_s)
      leading = words.take_while { it.match?(/\A@\w+\z/) }
      [leading.map { it.delete_prefix('@') }, words.drop(leading.size).join(' ').strip]
    end

    # The robots of +runnable+ named by +names+: the chief when there are
    # none, every robot for @crew.
    #
    # @param runnable [RobotLab::Robot, RobotLab::Network]
    # @param names [Array<String>]
    # @return [Found]
    def resolve(runnable, names)
      return Found.new(robots: [HistoryTransfer.chief_of(runnable)], unknown: []) if names.empty?

      members = HistoryTransfer.recipients(runnable)
      crew?(names) ? Found.new(robots: members, unknown: []) : matching(members, names)
    end

    # True when +names+ include @crew.
    def crew?(names)
      names.any? { it.casecmp?(MentionRouter::BROADCAST_TOKEN) }
    end

    # The members named by +names+ (case ignored), and the names no member has.
    #
    # @return [Found]
    def matching(members, names)
      matched = names.to_h { |name| [name, members.find { it.name.to_s.casecmp?(name) }] }
      Found.new(robots: matched.values.compact.uniq, unknown: matched.select { |_name, robot| robot.nil? }.keys)
    end
  end
end
