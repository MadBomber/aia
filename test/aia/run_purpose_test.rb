# frozen_string_literal: true

# test/aia/run_purpose_test.rb

require_relative '../test_helper'
require_relative '../../lib/aia/run_purpose'

class RunPurposeTest < Minitest::Test
  def test_there_is_no_purpose_outside_a_block
    assert_nil AIA::RunPurpose.current
  end

  def test_the_label_holds_inside_the_block_and_nests
    seen = AIA::RunPurpose.during(:debate) do
      [AIA::RunPurpose.current, AIA::RunPurpose.during('probe') { AIA::RunPurpose.current }, AIA::RunPurpose.current]
    end

    assert_equal %w[debate probe debate], seen
    assert_nil AIA::RunPurpose.current
  end

  # A special mode's robots run in threads of their own.
  def test_other_threads_see_the_label
    seen = AIA::RunPurpose.during('delegate') { Thread.new { AIA::RunPurpose.current }.value }

    assert_equal 'delegate', seen
  end

  def test_the_previous_label_comes_back_after_an_error
    assert_raises(RuntimeError) { AIA::RunPurpose.during('compaction') { raise 'boom' } }

    assert_nil AIA::RunPurpose.current
  end
end
