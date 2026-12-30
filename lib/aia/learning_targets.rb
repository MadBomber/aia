# frozen_string_literal: true

# lib/aia/learning_targets.rb
#
# Which robots a /learn is for. The text may open with @mentions, as a chat
# message can: /learn @alice TEXT teaches Alice, /learn @crew TEXT teaches
# every crew member, and /learn TEXT teaches the chief. A leading @word
# that names no robot is part of the text, as with /search
# ("/learn @param tags are required" teaches the chief that sentence).

require_relative 'history_transfer'

module AIA
  module LearningTargets
    module_function

    # Split /learn's words into the leading @mentions of robots of
    # +runnable+ (or @crew) and the text.
    #
    # @param words [Array<String>]
    # @param runnable [RobotLab::Robot, RobotLab::Network]
    # @return [Array(Array<String>, String)] mention names (without @) and the text
    def split(words, runnable)
      words   = Array(words).map(&:to_s)
      members = HistoryTransfer.recipients(runnable)
      leading = words.take_while { mention(it, members) }
      [leading.map { mention(it, members) }, words.drop(leading.size).join(' ').strip]
    end

    # The name in +word+ ("@alice" -> "alice") when it is @crew or names one
    # of +members+ (case ignored); nil otherwise.
    #
    # @return [String, nil]
    def mention(word, members)
      name = word[/\A@(#{MentionRouter::MENTION_NAME})\z/, 1]
      return nil unless name
      return name if crew?([name]) || members.any? { it.name.to_s.casecmp?(name) }

      nil
    end

    # The hint for a /learn whose text starts with an @word that names no
    # robot (a misspelled name, perhaps): "(no robot named @alcie; taught as
    # text)", or nil.
    #
    # @param text [String] the text from .split
    # @return [String, nil]
    def stray_mention(text)
      word = text[/\A@#{MentionRouter::MENTION_NAME}(?=\s|\z)/]
      "(no robot named #{word}; taught as text)" if word
    end

    # The robots of +runnable+ named by +names+: the chief when there are
    # none, every robot for @crew.
    #
    # @param runnable [RobotLab::Robot, RobotLab::Network]
    # @param names [Array<String>] names from .split
    # @return [Array<RobotLab::Robot>]
    def resolve(runnable, names)
      return [HistoryTransfer.chief_of(runnable)] if names.empty?

      members = HistoryTransfer.recipients(runnable)
      return members if crew?(names)

      members.select { |robot| names.any? { robot.name.to_s.casecmp?(it) } }
    end

    # True when +names+ include @crew.
    def crew?(names)
      names.any? { it.casecmp?(MentionRouter::BROADCAST_TOKEN) }
    end
  end
end
