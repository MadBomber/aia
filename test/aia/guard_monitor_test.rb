# frozen_string_literal: true

# test/aia/guard_monitor_test.rb

require_relative '../test_helper'
require_relative '../../lib/aia'

class GuardMonitorTest < Minitest::Test
  Ctx = Struct.new(:robot, :error)

  class FakeRobot
    attr_reader :cleared

    def initialize = @cleared = 0
    def name = 'Tobor'
    def budget_ledger = nil

    def clear_messages
      @cleared += 1
    end
  end

  def setup
    AIA::GuardMonitor.drain
    @robot = FakeRobot.new
    @loop  = RobotLab::ToolLoopError.new('Circuit breaker triggered: 3 tool calls exceeded max_tool_rounds (2)')
  end

  def teardown
    AIA::GuardMonitor.drain
  end

  def test_is_a_robot_lab_hook
    assert AIA::GuardMonitor < RobotLab::Hook
    assert_equal :guard_monitor, AIA::GuardMonitor.namespace
  end

  def test_install_registers_once
    registry = RobotLab::HookRegistry.new
    AIA::GuardMonitor.install!(registry)
    AIA::GuardMonitor.install!(registry)

    assert_equal(1, registry.registrations.count { it.handler_class == AIA::GuardMonitor })
  end

  def test_on_error_clears_the_robot_and_keeps_a_notice
    AIA::GuardMonitor.on_error(Ctx.new(@robot, @loop))

    assert_equal 1, @robot.cleared
    notices = AIA::GuardMonitor.drain
    assert_equal 1, notices.size
    assert_match(/\ATobor: Tool-call limit reached/, notices.first)
  end

  def test_the_same_error_is_recorded_once
    AIA::GuardMonitor.on_error(Ctx.new(@robot, @loop))
    assert AIA::GuardMonitor.handled?(@loop, @robot)

    assert_equal 1, @robot.cleared
    assert_equal 1, AIA::GuardMonitor.drain.size
  end

  def test_other_errors_are_ignored
    refute AIA::GuardMonitor.handled?(RobotLab::InferenceError.new('429'), @robot)
    AIA::GuardMonitor.on_error(Ctx.new(@robot, RuntimeError.new('boom')))

    assert_empty AIA::GuardMonitor.drain
  end

  def test_on_error_copes_with_a_context_without_a_robot
    AIA::GuardMonitor.on_error(Struct.new(:error).new(RobotLab::BudgetExceeded.new('budget exceeded for cost: 1 > 0.5')))

    assert_match(/\AA robot: Budget reached/, AIA::GuardMonitor.drain.first)
  end

  def test_one_notice_per_robot_and_kind_until_drained
    3.times { AIA::GuardMonitor.handled?(RobotLab::BudgetExceeded.new('budget exceeded for tokens: 30 > 10'), @robot) }
    AIA::GuardMonitor.handled?(@loop, @robot)
    AIA::GuardMonitor.handled?(RobotLab::BudgetExceeded.new('budget exceeded for tokens: 30 > 10'), nil)

    notices = AIA::GuardMonitor.drain
    assert_equal 3, notices.size
    assert_match(/\ATobor: Budget reached/, notices[0])
    assert_match(/\ATobor: Tool-call limit reached/, notices[1])
    assert_match(/\AA robot: Budget reached/, notices[2])

    AIA::GuardMonitor.handled?(RobotLab::BudgetExceeded.new('budget exceeded for tokens: 30 > 10'), @robot)
    assert_equal 1, AIA::GuardMonitor.drain.size
  end

  def test_token_and_cost_budget_stops_of_one_robot_are_separate_notices
    AIA::GuardMonitor.handled?(RobotLab::BudgetExceeded.new('budget exceeded for tokens: 30 > 10'), @robot)
    AIA::GuardMonitor.handled?(RobotLab::BudgetExceeded.new('budget exceeded for cost: 0.6 > 0.5'), @robot)
    AIA::GuardMonitor.handled?(RobotLab::InferenceError.new('Cost budget exceeded: $0.6 used, budget is $0.5'), @robot)

    assert_equal 2, AIA::GuardMonitor.drain.size
  end

  def test_withdraw_forgets_the_notice_for_an_error
    refused = RobotLab::BudgetExceeded.new('budget exceeded for tokens: 30 > 10')
    AIA::GuardMonitor.handled?(refused, @robot)
    AIA::GuardMonitor.handled?(@loop, @robot)

    AIA::GuardMonitor.withdraw(refused)
    AIA::GuardMonitor.withdraw(RuntimeError.new('never recorded'))

    notices = AIA::GuardMonitor.drain
    assert_equal 1, notices.size
    assert_match(/Tool-call limit/, notices.first)
  end

  def test_every_tool_loop_repairs_the_robot_even_when_the_notice_is_collapsed
    2.times { AIA::GuardMonitor.handled?(RobotLab::ToolLoopError.new('Circuit breaker triggered'), @robot) }

    assert_equal 2, @robot.cleared
    assert_equal 1, AIA::GuardMonitor.drain.size
  end

  def test_stops_counts_every_guard_stop_and_survives_drain
    before = AIA::GuardMonitor.stops
    AIA::GuardMonitor.handled?(@loop, @robot)
    AIA::GuardMonitor.handled?(@loop, @robot)
    AIA::GuardMonitor.handled?(RuntimeError.new('no'), @robot)
    AIA::GuardMonitor.drain

    assert_equal before + 1, AIA::GuardMonitor.stops
  end

  def test_stopped_since
    mark = AIA::GuardMonitor.stops
    refute AIA::GuardMonitor.stopped_since?(mark)

    AIA::GuardMonitor.handled?(@loop, @robot)
    assert AIA::GuardMonitor.stopped_since?(mark)
  end

  def test_answer_after_recovers_an_overrun_answer_and_records_it
    answer = RubyLLM::Message.new(role: :assistant, content: 'paid for', input_tokens: 20, output_tokens: 5)
    @robot.define_singleton_method(:messages) { [answer] }
    overrun = RobotLab::InferenceError.new('Token budget exceeded: 25 tokens used, budget is 10')

    result = AIA::GuardMonitor.answer_after(overrun, @robot)

    assert_equal 'paid for', result.reply
    assert_match(/\ATobor: Budget reached/, AIA::GuardMonitor.drain.first)
  end

  def test_answer_after_is_nil_for_other_errors
    assert_nil AIA::GuardMonitor.answer_after(@loop, @robot)
    assert_nil AIA::GuardMonitor.answer_after(RuntimeError.new('x'), @robot)
    assert_empty AIA::GuardMonitor.drain
  end

  def test_drain_empties_the_queue
    AIA::GuardMonitor.handled?(@loop, @robot)
    AIA::GuardMonitor.drain

    assert_empty AIA::GuardMonitor.drain
  end

  # End to end through robot_lab: a robot whose run raises ToolLoopError
  # inside the :run hook family reaches the monitor through on_error.
  def test_fires_from_a_real_robot_lab_hook_run
    registry = RobotLab::HookRegistry.new
    AIA::GuardMonitor.install!(registry)
    ctx = RobotLab::RunHookContext.new(robot: @robot, request: 'hi')

    assert_raises(RobotLab::ToolLoopError) do
      RobotLab::Hooks.run(:run, ctx, registries: [registry]) { raise @loop }
    end
    assert_equal 1, @robot.cleared
    assert_equal 1, AIA::GuardMonitor.drain.size
  end
end
