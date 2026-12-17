# frozen_string_literal: true

# test/aia/timing_test.rb

require_relative '../test_helper'
require_relative '../../lib/aia'

class TimingTest < Minitest::Test
  def test_timed_returns_block_result_and_elapsed
    result, elapsed = AIA::Timing.timed { :done }

    assert_equal :done, result
    assert_kind_of Float, elapsed
    assert_operator elapsed, :>=, 0.0
  end

  def test_timed_measures_wall_clock
    _result, elapsed = AIA::Timing.timed { sleep 0.01 }
    assert_operator elapsed, :>=, 0.01
  end

  def test_timed_propagates_exceptions
    assert_raises(RuntimeError) { AIA::Timing.timed { raise 'boom' } }
  end

  # --- format_seconds ---

  def test_format_seconds_under_a_minute_is_seconds_with_one_decimal
    assert_equal '0.0s',  AIA::Timing.format_seconds(0)
    assert_equal '3.5s',  AIA::Timing.format_seconds(3.5)
    assert_equal '59.9s', AIA::Timing.format_seconds(59.94)
  end

  def test_format_seconds_from_a_minute_up_is_minutes_and_padded_seconds
    assert_equal '1m 00.0s',  AIA::Timing.format_seconds(60)
    assert_equal '2m 05.5s',  AIA::Timing.format_seconds(125.5)
    assert_equal '61m 01.0s', AIA::Timing.format_seconds(3661)
  end
end
