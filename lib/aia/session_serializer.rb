# frozen_string_literal: true

# lib/aia/session_serializer.rb
#
# Stateless conversion between a robot's conversation (RubyLLM::Message
# objects) and plain JSON-ready Hashes, for SessionStore.
#
# ruby_llm 2.x gives a faithful round trip: Message#to_h keeps role, content,
# model/provider, tool calls (id, name, arguments), the tool_call_id of a
# tool result, thinking text and signature, token counts, finish reason and
# the provider's raw reasoning/content blocks, and Message.new accepts that
# Hash back. What does not survive is what never could: the live HTTP
# response (#raw), content-filter verdicts (ruby_llm leaves them out of
# #to_h), per-attempt usage entries, and attachments that are not a path or
# URL (an IO cannot be written to JSON). Attachments whose file is gone by
# the time a session is restored are dropped, because the provider request
# would fail on them.

require 'json'
require 'time'
require_relative 'learnings_block'
require_relative 'learning_text'

module AIA
  module SessionSerializer
    TEXT_ROLES = %i[user assistant].freeze

    module_function

    # @param msg [RubyLLM::Message]
    # @return [Hash] JSON-ready (String keys)
    def message_to_h(msg)
      hash = msg.to_h
      attachments = hash[:attachments]&.filter_map { attachment_to_h(it) }
      hash[:attachments] = attachments.nil? || attachments.empty? ? nil : attachments
      JSON.parse(JSON.generate(hash.compact))
    end

    # @param hash [Hash] as written by message_to_h (String or Symbol keys)
    # @return [RubyLLM::Message]
    def message_from_h(hash)
      attrs = hash.transform_keys(&:to_sym)
      attachments = Array(attrs[:attachments]).select { attachment_available?(it) }
      attrs[:attachments] = attachments.empty? ? nil : attachments
      RubyLLM::Message.new(attrs)
    end

    # A path or URL attachment as a Hash; nil for one whose source is an IO
    # or other object JSON cannot hold.
    #
    # @param attachment [Hash]
    # @return [Hash, nil]
    def attachment_to_h(attachment)
      source = attachment[:source]
      return nil unless source.is_a?(String) || source.is_a?(Pathname)

      attachment.merge(source: source.to_s)
    end

    # Whether a saved attachment can still be sent: a URL, or a file that exists.
    #
    # @param attachment [Hash]
    # @return [Boolean]
    def attachment_available?(attachment)
      source = attachment.transform_keys(&:to_s)['source'].to_s
      source.match?(%r{\A[a-z][a-z0-9+.-]*://}i) || File.exist?(source)
    end

    # The robot's conversation without its system prompt, as Hashes.
    #
    # @param messages [Array<RubyLLM::Message>]
    # @return [Array<Hash>]
    def conversation_to_a(messages)
      Array(messages).reject { it.role == :system }.map { message_to_h(it) }
    end

    # Saved messages ready to restore, without the learnings block robot_lab
    # put in front of user messages: the robot adds its current learnings to
    # the next message, so a block is never doubled and a learning forgotten
    # before the save does not come back (see LearningsBlock). With +text_only+ (the robot now runs
    # a different model or provider) only plain user/assistant text turns are
    # kept, rebuilt without tool calls, thinking or provider blocks, since
    # those formats differ between providers.
    #
    # @param hashes [Array<Hash>]
    # @param text_only [Boolean]
    # @return [Array<RubyLLM::Message>]
    # :reek:BooleanParameter :reek:ControlParameter -- the caller decides once per robot whether its model changed
    def messages_from_a(hashes, text_only: false)
      messages = Array(hashes).map { LearningsBlock.strip_message(message_from_h(it)) }.reject { it.role == :system }
      return messages unless text_only

      messages.select { text_turn?(it) }.map { RubyLLM::Message.new(role: it.role, content: it.content) }
    end

    # A user or assistant message carrying text and no tool calls.
    #
    # @param msg [RubyLLM::Message]
    # @return [Boolean]
    def text_turn?(msg)
      TEXT_ROLES.include?(msg.role) && !msg.tool_call? && !msg.content.to_s.strip.empty?
    end

    # One robot's saved entry. A recruit (a robot added during the chat, not
    # built from the config) also keeps its system prompt, so it can be
    # recruited again with the same role when the session is resumed. The
    # learnings kept are the session-only ones: those not in +stored+ (the
    # LearningStore's), which the store loads into every robot anyway.
    #
    # @param robot [RobotLab::Robot]
    # @param recruit [Boolean]
    # @param stored [Array<String>] the saved learnings (Learnings.stored)
    # @return [Hash]
    # :reek:BooleanParameter :reek:ControlParameter -- the recorder knows which robots were recruited
    def robot_entry(robot, recruit: false, stored: [])
      entry = {
        'model'     => robot.model&.to_s,
        'provider'  => robot.provider&.to_s,
        'recruit'   => recruit,
        'learnings' => session_learnings(robot, stored),
        'messages'  => conversation_to_a(robot.messages)
      }
      entry['system_prompt'] = robot.system_prompt if recruit
      entry
    end

    # The robot's learnings that are not in the saved store, normalized as
    # the store and LearningReplay normalize them (LearningText).
    #
    # @return [Array<String>]
    def session_learnings(robot, stored)
      learned = robot.respond_to?(:learnings) ? robot.learnings : []
      normalized_learnings(learned) - normalized_learnings(stored)
    end

    # @param texts [Array<String>, nil]
    # @return [Array<String>] normalized, without empty or repeated ones
    def normalized_learnings(texts)
      Array(texts).map { LearningText.normalize(it) }.reject(&:empty?).uniq
    end

    # @param robot [RobotLab::Robot]
    # @return [Array<RubyLLM::Message>]
    def system_messages(robot)
      Array(robot.messages).select { it.role == :system }
    end

    # @param text [String, nil] ISO 8601
    # @return [Time, nil]
    def parse_time(text)
      text ? Time.iso8601(text) : nil
    rescue ArgumentError
      nil
    end
  end
end
