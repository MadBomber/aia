# frozen_string_literal: true

# lib/aia/message_copy.rb
#
# An independent copy of a RubyLLM::Message, for /checkpoint and saved
# sessions: a new Message with its own tool-call objects (the content and
# other strings are shared, not duplicated), so a later change to the
# original's tool calls does not reach the copy.
# ruby_llm 2.x round-trips Message#to_h through Message.new (tool calls,
# thinking text and signature, tokens, raw provider blocks), except that
# #to_h leaves out nil values while Message.new requires :content: an
# assistant reply with no text (reasoning only, or cut off while thinking)
# would raise KeyError. .attrs always supplies :content.

module AIA
  module MessageCopy
    module_function

    # @param msg [RubyLLM::Message]
    # @return [Hash] Message.new attributes (Symbol keys)
    def attrs(msg)
      { content: msg.content }.merge(msg.to_h)
    end

    # @param msg [RubyLLM::Message]
    # @return [RubyLLM::Message] a new, equal message with its own tool-call objects
    def copy(msg)
      RubyLLM::Message.new(attrs(msg))
    end
  end
end
