# frozen_string_literal: true

# lib/aia/learning_text.rb
#
# The one shape a learning has everywhere in aia: trailing whitespace off
# every line, no blank (or whitespace-only) lines, and no leading or trailing
# whitespace. /learn and LearningReplay teach robots normalized text, and
# LearningStore normalizes what it reads and writes, so a robot's copy and
# the saved copy are always the same string. Because a learning never holds
# a blank line, the learnings block robot_lab puts in front of a message
# ends at its first blank line (see LearningsBlock).

module AIA
  module LearningText
    module_function

    # @param text [#to_s]
    # @return [String] the normalized learning ('' when there is nothing)
    def normalize(text)
      text.to_s.split("\n").map(&:rstrip).reject(&:empty?).join("\n").strip
    end
  end
end
