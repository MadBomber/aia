# frozen_string_literal: true

# test/aia/turn_recorder_test.rb
#
# The hook that reports every robot run to the session tracker. Its
# registry is this test's own (RobotLab.hooks is stubbed), so it never
# leaks into other tests.

require_relative '../test_helper'
require_relative '../../lib/aia'

class TurnRecorderTest < Minitest::Test
  include LLMResultFactory

  def setup
    @hooks = RobotLab::HookRegistry.new
    RobotLab.stubs(:hooks).returns(@hooks)
    @tracker = AIA::SessionTracker.new
    AIA::TurnRecorder.tracker = @tracker
  end

  def teardown
    AIA::TurnRecorder.tracker = nil
    super
  end

  def run_context(robot, error: nil)
    RobotLab::RunHookContext.new(robot: robot, request: 'hi', error: error)
  end

  def bot = stub(name: 'Tobor', model: 'gpt-4o-mini')

  # Call a hook the way robot_lab does: inside the handler's namespace.
  def dispatch(hook, ctx)
    ctx.with_namespace(:turn_recorder) { AIA::TurnRecorder.public_send(hook, ctx) }
  end

  def test_install_registers_once
    AIA::TurnRecorder.install!
    AIA::TurnRecorder.install!

    assert_equal [AIA::TurnRecorder], @hooks.registrations.map(&:handler_class)
  end

  def test_after_run_records_the_response_with_the_time_since_before_run
    ctx = run_context(bot)
    dispatch(:before_run, ctx)
    ctx.response = robot_result(input_tokens: 10, output_tokens: 5, model_id: 'gpt-4o-mini')

    dispatch(:after_run, ctx)

    entry = @tracker.turns.first
    assert_equal ['gpt-4o-mini', 'Tobor', 15], entry.values_at(:model, :robot, :tokens)
    assert_operator entry[:elapsed], :>=, 0.0
    assert_equal 0, @tracker.turn_count
  end

  def test_a_run_is_labelled_with_the_current_purpose
    ctx = run_context(bot)
    ctx.response = robot_result(input_tokens: 10, output_tokens: 5)

    AIA::RunPurpose.during('compaction') { dispatch(:after_run, ctx) }

    assert_equal 'compaction', @tracker.turns.first[:purpose]
  end

  def test_after_run_without_before_run_records_no_elapsed_time
    ctx = run_context(bot)
    ctx.response = robot_result(input_tokens: 10, output_tokens: 5)

    dispatch(:after_run, ctx)

    assert_equal 0, @tracker.turns.first[:elapsed]
  end

  def test_on_error_records_the_answer_a_budget_stop_paid_for
    answer = robot_result(input_tokens: 20, output_tokens: 5)
    error = RobotLab::InferenceError.new('Token budget exceeded: 25 > 10')
    AIA::RobotGuard.stubs(:completed_result).with(error, anything).returns(answer)

    dispatch(:on_error, run_context(bot, error: error))

    assert_equal 25, @tracker.total_tokens
  end

  def test_on_error_ignores_other_errors
    dispatch(:on_error, run_context(bot, error: RuntimeError.new('boom')))

    assert_empty @tracker.turns
  end

  def test_on_error_ignores_network_and_task_errors
    ctx = RobotLab::NetworkRunHookContext.new(network: stub, context: {}, error: RuntimeError.new('boom'))
    AIA::RobotGuard.expects(:completed_result).never

    assert_nil AIA::TurnRecorder.on_error(ctx)
  end

  def test_record_without_a_tracker_does_nothing
    AIA::TurnRecorder.tracker = nil
    AIA.stubs(:session_tracker).returns(nil)

    assert_nil AIA::TurnRecorder.record(bot, robot_result(input_tokens: 1, output_tokens: 1))
  end

  def test_record_without_a_result_does_nothing
    @tracker.expects(:record_run).never

    AIA::TurnRecorder.record(bot, nil)
  end

  def test_tracker_defaults_to_the_session_tracker
    AIA::TurnRecorder.tracker = nil
    AIA.stubs(:session_tracker).returns(@tracker)

    assert_same @tracker, AIA::TurnRecorder.tracker
  end

  # A hook that raises would fail the robot's run.
  def test_a_failing_tracker_is_logged_not_raised
    @tracker.stubs(:record_run).raises(RuntimeError, 'disk full')
    AIA::LoggerManager.aia_logger.expects(:warn).with('Turn recording failed: RuntimeError: disk full')

    assert_nil AIA::TurnRecorder.record(bot, robot_result(input_tokens: 1, output_tokens: 1))
  end

  def test_a_robot_without_a_model_or_name_is_recorded_with_nils
    AIA::TurnRecorder.record(Object.new, robot_result(input_tokens: 1, output_tokens: 1))

    assert_nil @tracker.turns.first[:robot]
  end
end
