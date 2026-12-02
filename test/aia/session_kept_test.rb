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

  def test_none_is_empty
    assert_empty K::NONE
  end
end
