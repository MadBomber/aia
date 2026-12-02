# frozen_string_literal: true

# lib/aia/tool_round_openers.rb
#
# robot_lab's HistoryCompressor always keeps tool traffic (an assistant
# message that calls tools, and the tool results), but scores the user
# message that asked for it like any other and may drop it. The history can
# then start, after the system prompt, with an assistant tool call: a shape
# some providers and chat templates reject. ToolRoundOpeners puts back the
# user message that opened each tool round the compressor kept.

module AIA
  module ToolRoundOpeners
    module_function

    # +result+ with the opener of every retained tool round restored, in its
    # original place.
    #
    # @param original [Array<RubyLLM::Message>] the history before compression
    # @param result [Array] HistoryCompressor's output for it
    # @return [Array]
    def restore(original, result)
      fates   = fates(original, result)
      openers = openers_to_keep(original, fates)
      original.each_index.filter_map { fates[it] || (original[it] if openers.include?(it)) }
    end

    # What became of each original message: the message standing for it in
    # +result+ (itself, or the summary that replaced it), or nil when it was
    # dropped. +result+ keeps the original order, so one pass pairs them.
    #
    # @return [Array<Object, nil>] one entry per original message
    def fates(original, result)
      originals = original.to_h { [it, true] }.compare_by_identity
      cursor = 0
      original.map do |msg|
        candidate = result[cursor]
        next unless stands_for?(candidate, msg, originals)

        cursor += 1
        candidate
      end
    end

    # True when +candidate+ is +msg+, or a summary (a message not in the
    # original history) with +msg+'s role.
    def stands_for?(candidate, msg, originals)
      return false if candidate.nil?

      candidate.equal?(msg) || (!originals.key?(candidate) && candidate.role == msg.role)
    end

    # Indexes of dropped user messages that opened a retained tool round:
    # the last user message before a kept assistant tool call.
    #
    # @return [Array<Integer>]
    def openers_to_keep(original, fates)
      original.each_index.filter_map do |index|
        next unless fates[index] && tool_call?(original[index])

        opener = original.first(index).rindex { it.role == :user }
        opener if opener && fates[opener].nil?
      end
    end

    def tool_call?(msg)
      msg.role == :assistant && msg.respond_to?(:tool_calls) && !Array(msg.tool_calls).empty?
    end
  end
end
