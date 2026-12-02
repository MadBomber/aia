# frozen_string_literal: true

# test/aia/guard_error_handling_test.rb
#
# What happens when a robot guard stops a robot: in a chat turn (chief,
# @mention, special mode) the user is told and the session carries on; in a
# one-shot run aia exits with a one-line error. Real RobotLab robots are used
# where the error path runs through robot_lab itself; their LLM call (#ask)
# is replaced, so no request is made.

require_relative '../test_helper'
require_relative '../../lib/aia'

class GuardErrorHandlingTest < Minitest::Test
  TOOL_LOOP = 'Circuit breaker triggered: 3 tool calls exceeded max_tool_rounds (2)'

  def setup
    AIA::GuardMonitor.drain
    AIA::LLMErrorCollector.reset!
    AIA::GuardMonitor.install!
    AIA::LLMErrorCollector.install!
    @ui = stub_everything('ui_presenter')
  end

  def teardown
    AIA::GuardMonitor.drain
    AIA::LLMErrorCollector.reset!
  end

  # A real robot whose LLM call returns +tokens+ tokens, or raises +error+.
  def real_robot(name: 'Tobor', tokens: 25, error: nil, **guards)
    robot = RobotLab.build(name: name, model: 'gpt-4o-mini', system_prompt: 'Be brief.', **guards)
    robot.define_singleton_method(:ask) do |*, **|
      raise error if error

      RubyLLM::Message.new(role: :assistant, content: 'hi', input_tokens: tokens - 5, output_tokens: 5)
    end
    robot
  end

  # --- robot_lab -> GuardMonitor ------------------------------------------------

  def test_tool_loop_in_a_real_robot_clears_its_history
    robot = real_robot(error: RobotLab::ToolLoopError.new(TOOL_LOOP), max_tool_rounds: 2)
    robot.chat.add_message(role: :user, content: 'earlier turn')

    assert_raises(RobotLab::ToolLoopError) { robot.run('loop') }

    assert_equal [:system], robot.messages.map(&:role)
    notice = AIA::GuardMonitor.drain.first
    assert_match(/\ATobor: Tool-call limit reached/, notice)
    assert_includes notice, 'history was cleared'
  end

  def test_budget_overrun_in_a_crew_is_reported_with_spent_and_limit
    crew = AIA::RobotFactory.build_crew(real_robot(token_budget: 10))

    crew.run('hello')

    assert_match(/\ATobor: Token budget reached: 25 tokens used of 10\. Raise robot\.token_budget/,
                 AIA::GuardMonitor.drain.first)
  end

  def test_an_exhausted_budget_refuses_the_next_call
    robot = real_robot(token_budget: 10)
    assert_raises(RobotLab::InferenceError) { robot.run('first') }

    error = assert_raises(RobotLab::BudgetExceeded) { robot.run('second') }

    assert_equal 'Token budget reached: 25 tokens used of 10', AIA::RobotGuard.describe(error, robot)
  end

  # --- one-shot ---------------------------------------------------------------------

  def test_one_shot_budget_overrun_raises_a_one_line_llm_error
    orchestrator, config = pipeline(AIA::RobotFactory.build_crew(real_robot(token_budget: 10)))
    AIA.stubs(:chat?).returns(false)

    error = assert_raises(AIA::LLMError) { orchestrator.send(:run_step, 'p', config, nil) }

    assert_equal "LLM error in prompt 'p': Tobor: Token budget reached: 25 tokens used of 10", error.message
  end

  def test_pipeline_step_in_chat_shows_the_guard_notice
    orchestrator, config = pipeline(AIA::RobotFactory.build_crew(real_robot(token_budget: 10)))
    AIA.stubs(:chat?).returns(true)
    @ui.expects(:display_info).with(regexp_matches(/\ALLM error in prompt 'p'/))
    @ui.expects(:display_info).with(regexp_matches(/Raise robot\.token_budget/))

    orchestrator.send(:run_step, 'p', config, nil)
  end

  # --- chat: chief turn -----------------------------------------------------------

  def test_chat_turn_reports_the_guard_and_skips_the_generic_error
    chat_loop, runner = chat_loop_with_runner
    robot = real_robot(error: RobotLab::ToolLoopError.new(TOOL_LOOP))
    runner.stubs(:run).raises(RobotLab::ToolLoopError.new(TOOL_LOOP))
    @ui.expects(:display_info).with(regexp_matches(/Error communicating/)).never
    @ui.expects(:display_info).with(regexp_matches(/\ATobor: Tool-call limit reached/)).once

    chat_loop.send(:run_turn_on, robot, 'go')
  end

  def test_chat_turn_still_reports_unrelated_errors
    chat_loop, runner = chat_loop_with_runner
    runner.stubs(:run).raises(RobotLab::InferenceError.new('API request failed: 500'))
    @ui.expects(:display_info).with('Error communicating with AI: RobotLab::InferenceError: API request failed: 500')

    chat_loop.send(:run_turn_on, real_robot, 'go')
    assert_empty AIA::GuardMonitor.drain
  end

  # --- chat: @mention -------------------------------------------------------------

  def test_mention_turn_reports_the_guard_once
    runner = stub('streaming_runner')
    runner.stubs(:run).raises(RobotLab::BudgetExceeded.new('budget exceeded for cost: 0.6 > 0.5'))
    router = AIA::MentionRouter.new(ui_presenter: @ui, tracker: stub_everything, streaming_runner: runner)
    bot = real_robot(name: 'Ace')
    @ui.expects(:display_info).with(regexp_matches(/Error from/)).never

    router.send(:run_streamed, bot, 'hi')

    assert_match(/\AAce: Budget reached/, AIA::GuardMonitor.drain.first)
  end

  def test_concurrent_mention_reports_other_errors
    router = AIA::MentionRouter.new(ui_presenter: @ui, tracker: stub_everything, streaming_runner: nil)
    bot = real_robot(name: 'Ace')
    @ui.expects(:display_info).with('Error from Ace: RuntimeError: boom')

    router.send(:render_member, 'hi', bot, nil, 0.1, RuntimeError.new('boom'))
  end

  # --- special modes ----------------------------------------------------------------

  def test_special_mode_does_not_fall_back_after_a_guard_error
    handler = AIA::SpecialModeHandler.new(robot: nil, ui_presenter: @ui, tracker: nil)
    @ui.expects(:display_info).never

    assert handler.send(:ends_turn?, 'Spawn', RobotLab::ToolLoopError.new(TOOL_LOOP))
  end

  def test_special_mode_falls_back_after_other_errors
    handler = AIA::SpecialModeHandler.new(robot: nil, ui_presenter: @ui, tracker: nil)
    @ui.expects(:display_info).with('Spawn failed: boom. Falling back to normal mode.')

    refute handler.send(:ends_turn?, 'Spawn', RuntimeError.new('boom'))
  end

  private

  def pipeline(robot)
    config = OpenStruct.new(
      flags: OpenStruct.new(chat: false, tokens: false), models: [OpenStruct.new(name: 'gpt-4o-mini')],
      pipeline: [], context_files: [], prompts: OpenStruct.new(role: nil, skills: []),
      output: OpenStruct.new(file: nil), mcp_servers: []
    )
    AIA.stubs(:config).returns(config)
    AIA.stubs(:turn_state).returns(AIA::TurnState.new)
    prompt_handler = stub('prompt_handler', fetch_prompt: stub(to_s: 'hello', parameters: nil))
    orchestrator = AIA::PipelineOrchestrator.new(
      robot: robot, prompt_handler: prompt_handler, input_collector: nil,
      ui_presenter: @ui, session_tracker: stub_everything
    )
    @ui.stubs(:with_spinner).yields
    [orchestrator, config]
  end

  def chat_loop_with_runner
    runner = stub('streaming_runner')
    AIA::StreamingRunner.stubs(:new).returns(runner)
    AIA.stubs(:config).returns(OpenStruct.new(flags: OpenStruct.new(tokens: false), tool_filter: nil))
    chat_loop = AIA::ChatLoop.new(nil, @ui, nil)
    chat_loop.define_singleton_method(:run_turn_on) do |robot, prompt|
      run_streaming_turn(robot, prompt, nil)
      report_guard_notices
    end
    [chat_loop, runner]
  end
end
