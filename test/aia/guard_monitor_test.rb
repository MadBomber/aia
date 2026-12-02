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
