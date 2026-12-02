# frozen_string_literal: true

# lib/aia/session_checkpoints.rb
#
# Stateless conversion of /checkpoint's in-memory store to and from the
# session file. Each checkpoint keeps its name, position, sequence number
# (the order it was saved in), time and preview, and every robot's messages
# without the system prompt. The reserved pre-compact checkpoint /compact
# saves is an ordinary entry here.
#
# On restore each robot's current system prompt goes back in front, robots
# that now run another model get their text turns only, and the sequence
# numbers are renumbered 1..n in saved order (ContextDirectives#
# names_in_saved_order decides the order; entries from older files without
# a sequence come first).

require 'time'
require_relative 'session_serializer'

module AIA
  module SessionCheckpoints
    module_function

    # @param store [Hash{String => Hash}] ContextDirectives#checkpoint_store
    # @return [Hash{String => Hash}] JSON-ready
    def to_h(store)
      store.to_h do |name, data|
        [name.to_s, {
          'position'      => data[:position],
          'sequence'      => data[:sequence],
          'created_at'    => data[:created_at]&.iso8601,
          'topic_preview' => data[:topic_preview],
          'messages'      => data[:messages].to_h { |robot, msgs| [robot.to_s, SessionSerializer.conversation_to_a(msgs)] }
        }]
      end
    end

    # Rebuild checkpoint entries for the robots in +robots+, keeping the
    # saved sequence numbers (nil when the file had none). A checkpoint with
    # no matching robot left is dropped. Positions are recounted from the
    # restored first robot, as /checkpoint counts them.
    #
    # @param saved [Hash{String => Hash}] as written by .to_h
    # @param robots [Hash{String => RobotLab::Robot}]
    # @param text_only_for [#call] robot name -> Boolean (model changed)
    # @return [Hash{String => Hash}] ContextDirectives#checkpoint_store entries
    def from_h(saved, robots, text_only_for)
      Hash(saved).each_with_object({}) do |(name, data), store|
        messages = messages_for(data['messages'], robots, text_only_for)
        next if messages.empty?

        store[name] = entry(data, messages)
      end
    end

    # @return [Hash] one checkpoint_store entry
    # :reek:FeatureEnvy -- copies the saved fields into the store's shape
    def entry(data, messages)
      {
        messages: messages,
        position: messages.values.first.size,
        sequence: data['sequence'],
        created_at: SessionSerializer.parse_time(data['created_at']),
        topic_preview: data['topic_preview'].to_s
      }
    end

    # @return [Hash{String => Array<RubyLLM::Message>}]
    def messages_for(saved_messages, robots, text_only_for)
      Hash(saved_messages).each_with_object({}) do |(robot_name, hashes), out|
        robot = robots[robot_name]
        next unless robot

        restored = SessionSerializer.messages_from_a(hashes, text_only: text_only_for.call(robot_name))
        out[robot_name] = SessionSerializer.system_messages(robot) + restored
      end
    end

    # +store+ in +order+, with sequence numbers 1..n.
    #
    # @param store [Hash{String => Hash}]
    # @param order [Array<String>] the names, oldest first
    # @return [Hash{String => Hash}]
    def renumber(store, order)
      order.each_with_index.to_h { |name, index| [name, store[name].merge(sequence: index + 1)] }
    end
  end
end
