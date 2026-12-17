# frozen_string_literal: true

# test/aia/session_checkpoints_test.rb

require_relative '../test_helper'
require_relative 'support/session_doubles'

class SessionCheckpointsTest < Minitest::Test
  include SessionDoubles

  C = AIA::SessionCheckpoints

  def store
    sys = RubyLLM::Message.new(role: :system, content: 'old system')
    { '1' => { messages: { 'Tobor' => [sys, *tool_conversation] }, position: 5, sequence: 2,
               created_at: Time.utc(2026, 12, 1, 9), topic_preview: 'list the files' },
      'pre-compact' => { messages: { 'Tobor' => [sys, tool_conversation.first] }, position: 2, sequence: 1,
                         created_at: Time.utc(2026, 12, 1, 8), topic_preview: 'list the files' } }
  end

  def test_to_h
    entry = C.to_h(store)['1']
    assert_equal 5, entry['position']
    assert_equal 2, entry['sequence']
    assert_equal '2026-12-01T09:00:00Z', entry['created_at']
    assert_equal 'list the files', entry['topic_preview']
    assert_equal 4, entry['messages']['Tobor'].size
  end

  def test_from_h_puts_current_system_prompt_first_and_keeps_sequence
    robot = build_robot(system_prompt: 'new system')
    restored = C.from_h(C.to_h(store), { 'Tobor' => robot }, ->(_) { false })
    messages = restored['1'][:messages]['Tobor']
    assert_equal 'new system', messages.first.content
    assert_equal %i[system user assistant tool assistant], messages.map(&:role)
    assert_equal 5, restored['1'][:position]
    assert_equal 2, restored['1'][:sequence]
    assert_equal Time.utc(2026, 12, 1, 9), restored['1'][:created_at]
  end

  def test_pre_compact_round_trips
    restored = C.from_h(C.to_h(store), { 'Tobor' => build_robot }, ->(_) { false })
    assert_equal 1, restored['pre-compact'][:sequence]
    assert_equal 2, restored['pre-compact'][:position]
  end

  def test_from_h_text_only_recounts_position
    restored = C.from_h(C.to_h(store), { 'Tobor' => build_robot }, ->(_) { true })
    assert_equal 3, restored['1'][:position]
  end

  def test_from_h_drops_checkpoints_without_a_matching_robot
    assert_empty C.from_h(C.to_h(store), {}, ->(_) { false })
  end

  def test_from_h_leaves_a_missing_sequence_nil
    saved = C.to_h(store)
    saved['1'].delete('sequence')
    assert_nil C.from_h(saved, { 'Tobor' => build_robot }, ->(_) { false })['1'][:sequence]
  end

  def test_renumber_orders_and_numbers_from_one
    renumbered = C.renumber({ 'a' => { sequence: 7 }, 'b' => { sequence: nil } }, { 'b' => 1, 'a' => 2 })
    assert_equal %w[b a], renumbered.keys
    assert_equal([1, 2], renumbered.values.map { it[:sequence] })
  end

  def test_renumber_keeps_gaps_left_by_checkpoints_not_in_the_store
    renumbered = C.renumber({ 'c' => {}, 'a' => {} }, { 'a' => 1, 'b' => 2, 'c' => 3 })
    assert_equal({ 'a' => 1, 'c' => 3 }, renumbered.transform_values { it[:sequence] })
  end

  def test_numbering_puts_entries_without_a_sequence_first_in_file_order
    saved = { 'late' => { 'sequence' => 9 }, 'old2' => {}, 'early' => { 'sequence' => 4 }, 'old1' => { 'sequence' => 'x' } }
    assert_equal({ 'old2' => 1, 'old1' => 2, 'early' => 3, 'late' => 4 }, C.numbering(saved))
  end

  def test_numbering_of_nothing
    assert_empty C.numbering(nil)
  end

  # --- prefix slices ---

  def current_for(messages) = { 'Tobor' => AIA::SessionSerializer.conversation_to_a(messages) }

  def test_a_checkpoint_that_starts_the_conversation_is_saved_as_a_prefix
    saved = C.to_h(store, current_for(tool_conversation + [RubyLLM::Message.new(role: :user, content: 'more')]))
    assert_equal({ 'prefix' => 4 }, saved['1']['messages']['Tobor'])
    assert_equal({ 'prefix' => 1 }, saved['pre-compact']['messages']['Tobor'])
  end

  def test_a_detached_checkpoint_is_saved_in_full
    other = [RubyLLM::Message.new(role: :user, content: 'something else')]
    saved = C.to_h(store, current_for(other))
    assert_equal 4, saved['1']['messages']['Tobor'].size
  end

  def test_a_robot_without_a_current_conversation_gets_a_full_copy
    assert_kind_of Array, C.to_h(store, {})['1']['messages']['Tobor']
  end

  def test_from_h_resolves_a_prefix_against_the_saved_messages
    current  = current_for(tool_conversation)
    saved    = C.to_h(store, current)
    robots   = { 'Tobor' => build_robot }
    restored = C.from_h(saved, robots, ->(_) { false }, { 'Tobor' => { 'messages' => current['Tobor'] } })
    assert_equal %i[system user assistant tool assistant], restored['1'][:messages]['Tobor'].map(&:role)
    assert_equal %i[system user], restored['pre-compact'][:messages]['Tobor'].map(&:role)
  end

  def test_resolve
    assert_equal [1, 2], C.resolve({ 'prefix' => 2 }, [1, 2, 3])
    assert_equal [9], C.resolve([9], [1, 2, 3])
    assert_empty C.resolve({ 'prefix' => 2 }, nil)
  end
end
