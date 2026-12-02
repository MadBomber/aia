# frozen_string_literal: true

# lib/aia/learnings_block.rb
#
# robot_lab prepends a robot's learnings to every user message it sends
# (Robot#inject_learnings), and the message is stored that way in the
# robot's conversation:
#
#   LEARNINGS FROM PREVIOUS RUNS:
#   - Answer in metric units.
#
#   How far is it to Lyon?
#
# The block is not what the user wrote. LearningsBlock takes it off again
# where aia shows, compares or summarizes stored messages (/review, /search,
# checkpoint markers, /compact and /model summaries), and where /forget
# carries a conversation to the rebuilt crew, so a forgotten learning does
# not linger in earlier messages. The current learnings are added to the
# next message anyway.

module AIA
  module LearningsBlock
    HEADER = "LEARNINGS FROM PREVIOUS RUNS:\n"

    # The block: the header and the lines after it up to the first blank line.
    PATTERN = /\A#{Regexp.escape(HEADER)}.*?\n\n/m

    module_function

    # +text+ without a leading learnings block; anything else unchanged.
    #
    # @param text [Object] a message's content
    # @return [Object] a String without the block, or +text+ itself
    def strip(text)
      text.is_a?(String) && text.start_with?(HEADER) ? text.sub(PATTERN, '') : text
    end

    # +message+ without the learnings block, as a new user message; any
    # other message (assistant, tool, system, or a user message with
    # attachments, or anything that is not a message) is returned as it is.
    #
    # @param message [RubyLLM::Message]
    # @return [RubyLLM::Message]
    def strip_message(message)
      return message unless message.respond_to?(:role)

      content  = message.content
      stripped = message.role == :user ? strip(content) : content
      stripped.equal?(content) ? message : RubyLLM::Message.new(role: :user, content: stripped)
    end
  end
end
