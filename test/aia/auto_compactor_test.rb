# frozen_string_literal: true

# test/aia/auto_compactor_test.rb

require_relative '../test_helper'
require_relative '../../lib/aia'

class AutoCompactorTest < Minitest::Test
  Msg = Struct.new(:content)

  # Stands in for a RobotLab::Robot: messages plus compress_history.
  class FakeRobot
    attr_reader :messages, :compressions

    def initialize(messages, error: nil)
      @messages     = messages
      @error        = error
      @compressions = 0
    end

    def name = 'Tobor'

    def compress_history
      raise @error if @error

      @compressions += 1
    end
  end

  def chars(count) = [Msg.new('x' * count)]

  def test_estimated_tokens_is_characters_over_four
    assert_equal 0, AIA::AutoCompactor.estimated_tokens([])
    assert_equal 25, AIA::AutoCompactor.estimated_tokens([Msg.new('a' * 60), Msg.new('b' * 40)])
    assert_equal 2, AIA::AutoCompactor.estimated_tokens([Msg.new(nil), Msg.new('abcdefghi')])
  end

  def test_over_threshold_compares_against_the_window
    # 8000 chars ~ 2000 tokens; 80% of 2500 is 2000
    assert AIA::AutoCompactor.over_threshold?(chars(8000), 2500, 0.8)
    refute AIA::AutoCompactor.over_threshold?(chars(7996), 2500, 0.8)
  end

  def test_compact_compresses_when_over_threshold
    robot = FakeRobot.new(chars(40_000))

    assert AIA::AutoCompactor.compact(robot, 8192, 0.8)
    assert_equal 1, robot.compressions
  end

  def test_compact_leaves_a_short_conversation_alone
    robot = FakeRobot.new(chars(100))

    refute AIA::AutoCompactor.compact(robot, 8192, 0.8)
    assert_equal 0, robot.compressions
  end

  def test_compact_skips_without_the_classifier_gem
    robot = FakeRobot.new(chars(40_000), error: RobotLab::DependencyError.new('no classifier'))

    refute AIA::AutoCompactor.compact(robot, 8192, 0.8)
  end

  def test_for_window_returns_a_proc_robot_lab_can_call
    robot = FakeRobot.new(chars(40_000))
    strategy = AIA::AutoCompactor.for_window(8192, 0.8)

    strategy.call(robot)

    assert_equal 1, robot.compressions
  end

  # The override exists because robot_lab assumes a 200,000-token window for
  # models the registry doesn't know; 40,000 chars would never trigger there.
  def test_small_override_triggers_where_core_fallback_would_not
    refute AIA::AutoCompactor.over_threshold?(chars(40_000), 200_000, 0.8)
    assert AIA::AutoCompactor.over_threshold?(chars(40_000), 8192, 0.8)
  end
end
