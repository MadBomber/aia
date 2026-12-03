# frozen_string_literal: true

# lib/aia/tool_round_openers.rb
#
# robot_lab's HistoryCompressor always keeps tool traffic (an assistant
# message that calls tools, and the tool results), but scores the user
# message that asked for it like any other and may drop it. The history can
# then start, after the system prompt, with an assistant tool call: a shape
# some providers and chat templates reject. ToolRoundOpeners puts back the
# user message that opened each tool round the compressor kept.
#
# A condensed message comes back as a placeholder carrying only the role and
# the condensed text, so it is matched to the message it stands for through
# +condensed+: the source texts each condensed text was made from, as the
# condenser recorded them. An opener that was condensed counts as kept.

module AIA
  module ToolRoundOpeners
    module_function

    # +result+ with the opener of every retained tool round restored, in its
    # original place.
    #
    # @param original [Array<RubyLLM::Message>] the history before compression
    # @param result [Array] HistoryCompressor's output for it
    # @param condensed [Hash{String => Array<String>}] condensed text => the
    #   source texts it was made from
    # @return [Array]
    def restore(original, result, condensed = {})
      fates   = fates(original, result, condensed)
      openers = openers_to_keep(original, fates)
      original.each_index.filter_map { fates[it] || (original[it] if openers.include?(it)) }
    end

    # What became of each original message: the message standing for it in
    # +result+ (itself, or the condensed placeholder made from it), or nil
    # when it was dropped. +result+ keeps the original order, so one pass
    # pairs them.
    #
    # @return [Array<Object, nil>] one entry per original message
    def fates(original, result, condensed)
      cursor = 0
      original.map do |msg|
        candidate = result[cursor]
        next unless stands_for?(candidate, msg, condensed)

        cursor += 1
        candidate
      end
    end

    # True when +candidate+ is +msg+, or a condensed placeholder made from
    # +msg+'s text.
    def stands_for?(candidate, msg, condensed)
      return false if candidate.nil?
      return true if candidate.equal?(msg)

      candidate.role == msg.role && condensed.fetch(candidate.content.to_s, []).include?(text_of(msg))
    end

    # The text HistoryCompressor scores (and condenses) for +msg+.
    def text_of(msg)
      content = msg.content
      content.is_a?(Array) ? content.filter_map { it[:text] || it['text'] }.join(' ') : content.to_s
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
      end.uniq
    end

    def tool_call?(msg)
      msg.role == :assistant && msg.respond_to?(:tool_calls) && !Array(msg.tool_calls).empty?
    end
  end
end
