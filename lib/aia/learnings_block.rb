# frozen_string_literal: true

# lib/aia/learnings_block.rb
#
# robot_lab prepends a robot's learnings to every user message it sends
# (Robot#inject_learnings), and the message is stored that way in the
# robot's conversation:
#
#   LEARNINGS FROM PREVIOUS RUNS:
#   - Answer in metric units.
#   - The staging database is read-only;
#   ask before suggesting migrations.
#
#   How far is it to Lyon?
#
# The block is not what the user wrote. LearningsBlock takes it off again
# where aia shows, compares, searches or summarizes stored messages
# (/review, /search, checkpoint markers, /compact, /model summaries and
# replays), and where /forget and /restore put messages back, so a
# forgotten learning does not linger in earlier messages. The current
# learnings are added to the next message anyway.
#
# The block is recognized by its shape: the header, a "- " line, any
# further non-blank lines (more items, or the continuation lines of a
# multi-line learning), then a blank line. A learning never holds a blank
# line (LearningText), so the first blank line ends the block. A block
# added twice (as an older aia's /model replay did) is taken off whole.
# A message the user typed that starts with the header followed by such a
# list cannot be told apart and loses it too; one that starts with the
# header but has no "- " line after it is left alone.

module AIA
  module LearningsBlock
    HEADER = "LEARNINGS FROM PREVIOUS RUNS:\n"

    # One block: the header, a "- " item, further non-blank lines, a blank line.
    BLOCK = /#{Regexp.escape(HEADER)}- [^\n]*(?:\n[^\n]+)*\n\n/

    # One or more blocks at the start of a message.
    PATTERN = /\A(?:#{BLOCK})+/

    module_function

    # +text+ without the learnings block(s) at its start; anything else
    # unchanged.
    #
    # @param text [Object] a message's content
    # @return [Object] a String without the block, or +text+ itself
    def strip(text)
      found = text.is_a?(String) && text.start_with?(HEADER) && PATTERN.match(text)
      found ? found.post_match : text
    end

    # +message+ without the learnings block, as a copy that keeps every
    # other field (attachments, tokens, model, cache markers); any message
    # that is not a user message with a block is returned as it is.
    #
    # @param message [RubyLLM::Message]
    # @return [RubyLLM::Message]
    def strip_message(message)
      return message unless message.respond_to?(:role) && message.role == :user

      content  = message.content
      stripped = strip(content)
      stripped.equal?(content) ? message : message.with(content: stripped)
    end
  end
end
