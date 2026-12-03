# frozen_string_literal: true

# test/aia/robot_guard_test.rb

require_relative '../test_helper'
require_relative '../../lib/aia'

class RobotGuardTest < Minitest::Test
  # A robot with a name, a budget ledger and a history that can be cleared.
  class FakeRobot
    attr_reader :name, :budget_ledger, :cleared

    def initialize(name: 'Tobor', ledger: nil)
      @name          = name
      @budget_ledger = ledger
      @cleared       = 0
    end

    def clear_messages
      @cleared += 1
      self
    end
  end

  TOOL_LOOP   = RobotLab::ToolLoopError.new('Circuit breaker triggered: 6 tool calls exceeded max_tool_rounds (5)')
  REFUSED     = RobotLab::BudgetExceeded.new('budget exceeded for tokens: 1500 > 1000')
  OVER_TOKENS = RobotLab::InferenceError.new('Token budget exceeded: 1500 tokens used, budget is 1000')
  OVER_COST   = RobotLab::InferenceError.new('Cost budget exceeded: $0.620000 used, budget is $0.500000')
  OTHER       = RobotLab::InferenceError.new('API request failed: 429 Too Many Requests')

  def ledger(limits, consumed)
    RobotLab::Budget::Ledger.new(limits: limits, consumed: consumed)
  end

  def test_kind
    assert_equal :tool_loop, AIA::RobotGuard.kind(TOOL_LOOP)
    assert_equal :budget, AIA::RobotGuard.kind(REFUSED)
    assert_equal :budget, AIA::RobotGuard.kind(OVER_TOKENS)
    assert_equal :budget, AIA::RobotGuard.kind(OVER_COST)
    assert_nil AIA::RobotGuard.kind(OTHER)
    assert_nil AIA::RobotGuard.kind(RuntimeError.new('Token budget exceeded: no'))
    assert_nil AIA::RobotGuard.kind(nil)
  end

  def test_guard_error
    assert AIA::RobotGuard.guard_error?(TOOL_LOOP)
    refute AIA::RobotGuard.guard_error?(OTHER)
  end

  def test_recover_repairs_the_robot_after_a_tool_loop
    robot = FakeRobot.new

    # FakeRobot has no replace_messages, so the repair falls back to clearing.
    assert_equal :cleared, AIA::RobotGuard.recover!(TOOL_LOOP, robot)
    assert_equal 1, robot.cleared
  end

  def test_recover_leaves_history_alone_for_budgets_and_unknown_robots
    robot = FakeRobot.new

    assert_nil AIA::RobotGuard.recover!(OVER_TOKENS, robot)
    assert_nil AIA::RobotGuard.recover!(TOOL_LOOP, nil)
    assert_equal 0, robot.cleared
  end

  def test_describe_tool_loop
    assert_equal 'Tool-call limit reached (Circuit breaker triggered: 6 tool calls exceeded max_tool_rounds (5))',
                 AIA::RobotGuard.describe(TOOL_LOOP)
  end

  def test_describe_token_budget_from_the_ledger
    robot = FakeRobot.new(ledger: ledger({ tokens: 10_000 }, { tokens: 12_034 }))

    assert_equal 'Token budget reached: 12,034 tokens used of 10,000', AIA::RobotGuard.describe(OVER_TOKENS, robot)
    assert_equal 'Token budget reached: 12,034 tokens used of 10,000', AIA::RobotGuard.describe(REFUSED, robot)
  end

  def test_describe_cost_budget_from_the_ledger
    robot = FakeRobot.new(ledger: ledger({ cost: 0.5 }, { cost: 0.62 }))

    assert_equal 'Cost budget reached: $0.6200 spent of $0.5000', AIA::RobotGuard.describe(OVER_COST, robot)
  end

  def test_describe_budget_without_a_ledger_uses_robot_labs_message
    assert_equal "Budget reached (#{OVER_TOKENS.message})", AIA::RobotGuard.describe(OVER_TOKENS)
    assert_equal "Budget reached (#{REFUSED.message})", AIA::RobotGuard.describe(REFUSED, FakeRobot.new)
  end

  def test_describe_other_errors
    assert_equal "RobotLab::InferenceError: #{OTHER.message}", AIA::RobotGuard.describe(OTHER)
  end

  def test_notice_after_a_tool_loop_says_what_the_repair_did
    trimmed = AIA::RobotGuard.notice(TOOL_LOOP, FakeRobot.new, recovery: :trimmed)

    assert_match(/\ATobor: Tool-call limit reached/, trimmed)
    assert_includes trimmed, 'The stopped turn (the last message Tobor was given and its unfinished tool calls) was removed ' \
                             'from its conversation; the rest is kept. Ask again if you still need an answer.'
    refute_includes trimmed, "\n"
    assert_includes AIA::RobotGuard.notice(TOOL_LOOP, FakeRobot.new, recovery: :intact), "Tobor's conversation is unchanged."
    assert_includes AIA::RobotGuard.notice(TOOL_LOOP, FakeRobot.new, recovery: :cleared),
                    "Tobor's conversation history was cleared"
  end

  def test_notice_after_a_tool_loop_without_a_robot
    notice = AIA::RobotGuard.notice(TOOL_LOOP, nil)

    assert_match(/\AA robot: /, notice)
    assert_includes notice, '/clear'
  end

  def test_notice_for_a_budget_names_the_key_to_raise
    assert_includes AIA::RobotGuard.notice(OVER_TOKENS, FakeRobot.new), 'robot.token_budget'
    assert_includes AIA::RobotGuard.notice(OVER_COST, FakeRobot.new), 'robot.cost_budget'
  end

  # --- completed_result ---------------------------------------------------------

  # A robot whose chat ends with +last+.
  def robot_ending_with(last)
    robot = FakeRobot.new
    robot.define_singleton_method(:messages) { [RubyLLM::Message.new(role: :user, content: 'q'), last].compact }
    robot
  end

  def test_overrun_is_only_the_post_call_budget_error
    assert AIA::RobotGuard.overrun?(OVER_TOKENS)
    assert AIA::RobotGuard.overrun?(OVER_COST)
    refute AIA::RobotGuard.overrun?(REFUSED)
    refute AIA::RobotGuard.overrun?(TOOL_LOOP)
    refute AIA::RobotGuard.overrun?(OTHER)
  end

  def test_completed_result_recovers_the_answer_and_its_tokens
    answer = RubyLLM::Message.new(role: :assistant, content: 'The answer.', input_tokens: 1400, output_tokens: 100)

    result = AIA::RobotGuard.completed_result(OVER_TOKENS, robot_ending_with(answer))

    assert_instance_of RobotLab::RobotResult, result
    assert_equal 'Tobor', result.robot_name
    assert_equal 'The answer.', result.reply
    assert_equal [1400, 100], [result.input_tokens, result.output_tokens]
    assert_same answer, result.raw
    assert_equal({ input_tokens: 1400, output_tokens: 100, model_id: nil }, AIA::Utility.token_usage(result))
  end

  def test_completed_result_reads_duck_typed_token_counts
    answer = Struct.new(:role, :content, :input_tokens, :output_tokens).new(:assistant, 'hi', 7, 3)

    result = AIA::RobotGuard.completed_result(OVER_COST, robot_ending_with(answer))

    assert_equal [7, 3], [result.input_tokens, result.output_tokens]
  end

  def test_completed_result_is_nil_without_an_answer
    assert_nil AIA::RobotGuard.completed_result(OVER_TOKENS, robot_ending_with(nil))
    assert_nil AIA::RobotGuard.completed_result(OVER_TOKENS, robot_ending_with(RubyLLM::Message.new(role: :assistant, content: ' ')))
    assert_nil AIA::RobotGuard.completed_result(OVER_TOKENS, nil)
    tool_round = RubyLLM::Message.new(role: :assistant, content: 'Let me look that up.',
                                      tool_calls: [RubyLLM::ToolCall.new(id: 'c1', name: 'lookup')])
    assert_nil AIA::RobotGuard.completed_result(OVER_TOKENS, robot_ending_with(tool_round))
    assert_nil AIA::RobotGuard.completed_result(REFUSED, robot_ending_with(RubyLLM::Message.new(role: :assistant, content: 'x')))
    assert_nil AIA::RobotGuard.completed_result(OTHER, robot_ending_with(RubyLLM::Message.new(role: :assistant, content: 'x')))
  end

  def test_group_digits
    assert_equal '0', AIA::RobotGuard.group_digits(0)
    assert_equal '999', AIA::RobotGuard.group_digits(999)
    assert_equal '1,234,567', AIA::RobotGuard.group_digits(1_234_567)
  end
end
