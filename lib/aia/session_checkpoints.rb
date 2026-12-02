# frozen_string_literal: true

# lib/aia/session_checkpoints.rb
#
# Stateless conversion of /checkpoint's in-memory store to and from the
# session file. Each checkpoint keeps its name, position, sequence number
# (the order it was saved in), time and preview, and every robot's messages
# without the system prompt. The reserved pre-compact checkpoint /compact
# saves is an ordinary entry here.
#
# A robot's slice of a checkpoint that is the start of its current
# conversation (the usual case: nothing was compacted or restored since) is
# saved as {"prefix": N}, the first N of the robot's saved messages, instead
# of a second full copy. Only a slice that no longer matches is written out
# in full.
#
# On restore each robot's current system prompt goes back in front, robots
# that now run another model get their text turns only, and the sequence
# numbers are renumbered 1..n in saved order across every checkpoint in the
# file (.numbering: entries without a sequence come first, in file order,
# as ContextDirectives#names_in_saved_order has it), including checkpoints
# that hold only robots the resume could not restore (see SessionKept).

require 'time'
require_relative 'session_serializer'

module AIA
  module SessionCheckpoints
    module_function

    # @param store [Hash{String => Hash}] ContextDirectives#checkpoint_store
    # @param current [Hash{String => Array<Hash>}] each robot's saved
    #   messages (SessionSerializer.conversation_to_a of its conversation)
    # @return [Hash{String => Hash}] JSON-ready
    def to_h(store, current = {})
      store.to_h do |name, data|
        [name.to_s, {
          'position'      => data[:position],
          'sequence'      => data[:sequence],
          'created_at'    => data[:created_at]&.iso8601,
          'topic_preview' => data[:topic_preview],
          'messages'      => data[:messages].to_h { |robot, msgs| [robot.to_s, slice(msgs, current[robot.to_s])] }
        }]
      end
    end

    # One robot's checkpoint messages: a prefix reference when they are the
    # start of +saved+, else the messages in full.
    #
    # @param messages [Array<RubyLLM::Message>]
    # @param saved [Array<Hash>, nil] the robot's current saved messages
    # @return [Hash, Array<Hash>]
    def slice(messages, saved)
      hashes = SessionSerializer.conversation_to_a(messages)
      count  = hashes.size
      saved && count <= saved.size && saved.first(count) == hashes ? { 'prefix' => count } : hashes
    end

    # A saved slice as message Hashes: a prefix resolved against +saved+.
    #
    # @param slice [Hash, Array<Hash>]
    # @param saved [Array<Hash>, nil] the robot's saved messages
    # @return [Array<Hash>]
    def resolve(slice, saved)
      slice.is_a?(Hash) ? Array(saved).first(slice['prefix'].to_i) : Array(slice)
    end

    # Rebuild checkpoint entries for the robots in +robots+, keeping the
    # saved sequence numbers (nil when the file had none). A checkpoint with
    # no matching robot left is dropped. Positions are recounted from the
    # restored first robot, as /checkpoint counts them.
    #
    # @param saved [Hash{String => Hash}] as written by .to_h
    # @param robots [Hash{String => RobotLab::Robot}]
    # @param text_only_for [#call] robot name -> Boolean (model changed)
    # @param saved_robots [Hash{String => Hash}] the file's robot entries, for prefix slices
    # @return [Hash{String => Hash}] ContextDirectives#checkpoint_store entries
    def from_h(saved, robots, text_only_for, saved_robots = {})
      Hash(saved).each_with_object({}) do |(name, data), store|
        messages = messages_for(data['messages'], robots, text_only_for, saved_robots)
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
    def messages_for(saved_messages, robots, text_only_for, saved_robots)
      Hash(saved_messages).each_with_object({}) do |(robot_name, slice), out|
        robot = robots[robot_name]
        next unless robot

        hashes   = resolve(slice, saved_robots.dig(robot_name, 'messages'))
        restored = SessionSerializer.messages_from_a(hashes, text_only: text_only_for.call(robot_name))
        out[robot_name] = SessionSerializer.system_messages(robot) + restored
      end
    end

    # Sequence numbers 1..n for every checkpoint in the file, oldest first:
    # those without a sequence first, in file order, then by sequence.
    #
    # @param saved [Hash{String => Hash}] the file's checkpoints
    # @return [Hash{String => Integer}]
    def numbering(saved)
      saved = Hash(saved)
      order = saved.keys.sort_by.with_index do |name, index|
        sequence = saved[name]['sequence']
        sequence.is_a?(Integer) ? [1, sequence] : [0, index]
      end
      order.each_with_index.to_h { |name, index| [name, index + 1] }
    end

    # +store+ in the order of +numbers+, each entry with its number.
    #
    # @param store [Hash{String => Hash}]
    # @param numbers [Hash{String => Integer}] see .numbering
    # @return [Hash{String => Hash}]
    def renumber(store, numbers)
      store.sort_by { |name, _entry| numbers.fetch(name, 0) }.to_h { |name, entry| [name, entry.merge(sequence: numbers[name])] }
    end
  end
end
