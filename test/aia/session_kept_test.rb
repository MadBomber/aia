# frozen_string_literal: true

# test/aia/session_kept_test.rb

require_relative '../test_helper'

class SessionKeptTest < Minitest::Test
  K = AIA::SessionKept

  def data
    {
      'robots' => { 'Tobor' => { 'messages' => [] }, 'Spark' => { 'messages' => [{ 'role' => 'user' }] } },
      'checkpoints' => {
        'a' => { 'messages' => { 'Tobor' => [], 'Spark' => { 'prefix' => 1 } } },
        'b' => { 'messages' => { 'Tobor' => [] } }
      }
    }
  end

  def test_from_takes_the_entries_and_checkpoint_slices_of_the_named_robots
    kept = K.from(data, ['Spark'])
    assert_equal ['Spark'], kept.names
    assert_equal({ 'a' => { 'Spark' => { 'prefix' => 1 } } }, kept.slices)
  end

  def test_from_with_no_names_is_empty
    assert_empty K.from(data, [])
  end

  def test_from_a_file_without_checkpoints
    assert_equal ['Spark'], K.from({ 'robots' => data['robots'] }, ['Spark']).names
  end

  def test_without_drops_entries_and_slices
    kept = K.from(data, ['Spark'])
    assert_empty kept.without(['Spark'])
    assert_empty kept.without(['Spark']).slices
    assert_same kept, kept.without(['Other'])
  end

  def test_merge_slices_puts_kept_slices_into_checkpoints_that_still_exist
    kept  = K.from(data, ['Spark'])
    saved = { 'a' => { 'position' => 1, 'messages' => { 'Tobor' => [] } }, 'c' => { 'messages' => {} } }
    merged = kept.merge_slices(saved)
    assert_equal({ 'Spark' => { 'prefix' => 1 }, 'Tobor' => [] }, merged['a']['messages'])
    assert_equal({}, merged['c']['messages'])
    refute merged.key?('b')
  end

  def only_spark
    data.tap { it['checkpoints']['s'] = { 'sequence' => 7, 'topic_preview' => 'p', 'messages' => { 'Spark' => { 'prefix' => 1 } } } }
  end

  def test_from_keeps_a_checkpoint_of_kept_robots_whole_with_its_new_number
    kept = K.from(only_spark, ['Spark'], { 's' => 3 })
    assert_equal ['s'], kept.checkpoints.keys
    assert_equal 3, kept.checkpoints['s']['sequence']
    assert_equal 'p', kept.checkpoints['s']['topic_preview']
    refute kept.slices.key?('s')
  end

  def test_from_keeps_the_saved_sequence_without_a_new_number
    assert_equal 7, K.from(only_spark, ['Spark']).checkpoints['s']['sequence']
  end

  def test_only_needs_messages_of_the_named_robots_only
    assert K.only?({ 'messages' => { 'Spark' => [] } }, ['Spark'])
    refute K.only?({ 'messages' => { 'Spark' => [], 'Tobor' => [] } }, ['Spark'])
    refute K.only?({ 'messages' => {} }, ['Spark'])
  end

  def test_whole_checkpoints_takes_only_those_of_the_named_robots
    whole = K.whole_checkpoints(only_spark['checkpoints'], ['Spark'], {})
    assert_equal ['s'], whole.keys
  end

  def test_merge_slices_adds_checkpoints_of_kept_robots
    merged = K.from(only_spark, ['Spark']).merge_slices({ 'a' => { 'messages' => { 'Tobor' => [] } } })
    assert_equal %w[s a], merged.keys
    assert_equal({ 'Spark' => { 'prefix' => 1 } }, merged['s']['messages'])
  end

  def test_a_live_checkpoint_of_the_same_name_replaces_a_kept_one
    live = { 's' => { 'messages' => { 'Tobor' => [] } } }
    assert_equal live, K.from(only_spark, ['Spark']).merge_slices(live)
  end

  def test_without_drops_checkpoints_of_the_dropped_robots
    assert_empty K.from(only_spark, ['Spark']).without(['Spark']).checkpoints
  end

  def test_none_is_empty
    assert_empty K::NONE
  end
end
