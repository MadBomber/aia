# frozen_string_literal: true

# test/aia/guard_error_handling_test.rb
#
# What happens when a robot guard stops a robot: in a chat turn (chief,
# @mention, special mode) the user is told and the session carries on; in a
# one-shot run aia exits with a one-line error. The answer of a call that
# crossed a budget is shown and recorded like any other. Real RobotLab robots
# are used where the error path runs through robot_lab itself; their LLM call
# (#ask) is replaced, so no request is made.
#
# The hooks are installed on a registry of this test's own (RobotLab.hooks is
# stubbed), so they never leak into other tests.

require_relative '../test_helper'
require_relative '../../lib/aia'
require_relative '../../lib/aia/debate_handler'
require_relative '../../lib/aia/prompt_decomposer'

class GuardErrorHandlingTest < Minitest::Test
  TOOL_LOOP = 'Circuit breaker triggered: 3 tool calls exceeded max_tool_rounds (2)'

  def setup
    AIA::GuardMonitor.drain
    AIA::LLMErrorCollector.reset!
    @hooks = RobotLab::HookRegistry.new
    RobotLab.stubs(:hooks).returns(@hooks)
    AIA::GuardMonitor.install!
    AIA::LLMErrorCollector.install!
    @ui = stub_everything('ui_presenter')
    @tracker = stub_everything('tracker')
  end

  def teardown
    AIA::GuardMonitor.drain
    AIA::LLMErrorCollector.reset!
  end

  # A real robot whose LLM call answers 'hi' using +tokens+ tokens, or
  # raises +error+. Like ruby_llm's, the call adds the user message and the
  # answer to the robot's chat.
  def real_robot(name: 'Tobor', tokens: 25, error: nil, answer: 'hi', model: 'gpt-4o-mini', **guards)
    robot = RobotLab.build(name: name, model: model, system_prompt: 'Be brief.', **guards)
    robot.define_singleton_method(:ask) do |prompt = nil, *, **|
      chat.add_message(role: :user, content: prompt.to_s)
      raise error if error

      reply = RubyLLM::Message.new(role: :assistant, content: answer, input_tokens: tokens - 5, output_tokens: 5,
                                   model: model)
      chat.add_message(reply)
      reply
    end
    robot
  end

  # A real robot whose budget is already used up, so its next call is refused.
  def exhausted_robot(name)
    robot = real_robot(name: name, token_budget: 10)
    assert_raises(RobotLab::InferenceError) { robot.run('spend it') }
    AIA::GuardMonitor.drain
    robot
  end

  def overrun_notice = /\ATobor: Token budget reached: 25 tokens used of 10\. Raise robot\.token_budget/

  # --- robot_lab -> GuardMonitor ------------------------------------------------

  # The breaker raises in before_tool_call, after the assistant's tool round
  # was added to the chat and before any result.
  def test_tool_loop_drops_only_the_stopped_turn
    robot = real_robot(max_tool_rounds: 2)
    robot.chat.add_message(role: :user, content: 'earlier turn')
    robot.chat.add_message(role: :assistant, content: 'earlier answer')
    robot.define_singleton_method(:ask) do |prompt = nil, *, **|
      chat.add_message(role: :user, content: prompt)
      chat.add_message(RubyLLM::Message.new(role: :assistant, content: '',
                                            tool_calls: [RubyLLM::ToolCall.new(id: 'c1', name: 'lookup')]))
      raise RobotLab::ToolLoopError, TOOL_LOOP
    end

    assert_raises(RobotLab::ToolLoopError) { robot.run('loop') }

    assert_equal ['Be brief.', 'earlier turn', 'earlier answer'], robot.messages.map(&:content)
    robot.chat.ask_later('next') # ruby_llm accepts a new request
    notice = AIA::GuardMonitor.drain.first
    assert_match(/\ATobor: Tool-call limit reached/, notice)
    assert_includes notice, 'The stopped turn (the last message Tobor was given and its unfinished tool calls) was removed'
  end

  def test_budget_overrun_in_a_crew_is_reported_with_spent_and_limit
    crew = AIA::RobotFactory.build_crew(real_robot(token_budget: 10))

    crew.run('hello')

    assert_match overrun_notice, AIA::GuardMonitor.drain.first
  end

  def test_an_exhausted_budget_refuses_the_next_call
    robot = real_robot(token_budget: 10)
    assert_raises(RobotLab::InferenceError) { robot.run('first') }

    error = assert_raises(RobotLab::BudgetExceeded) { robot.run('second') }

    assert_equal 'Token budget reached: 25 tokens used of 10', AIA::RobotGuard.describe(error, robot)
  end

  # --- one-shot and pipeline steps ---------------------------------------------------

  def test_one_shot_overrun_shows_the_paid_for_answer_then_fails_in_one_line
    orchestrator, config = pipeline(AIA::RobotFactory.build_crew(real_robot(token_budget: 10, answer: 'The answer.')))
    AIA.stubs(:chat?).returns(false)
    @ui.expects(:display_ai_response).with('The answer.').once
    @tracker.expects(:record_turn).with(has_entries(input: 'hello', result: instance_of(RobotLab::RobotResult))).once

    error = assert_raises(AIA::LLMError) { orchestrator.send(:run_step, 'p', config, nil) }

    assert_equal "LLM error in prompt 'p': Tobor: Token budget reached: 25 tokens used of 10", error.message
  end

  def test_pipeline_step_in_chat_shows_the_answer_and_the_guard_stop_once
    orchestrator, config = pipeline(AIA::RobotFactory.build_crew(real_robot(token_budget: 10, answer: 'The answer.')))
    AIA.stubs(:chat?).returns(true)
    @ui.expects(:display_ai_response).with('The answer.').once
    @ui.expects(:display_info).with(regexp_matches(/LLM error in prompt/)).never
    @ui.expects(:display_info).with(regexp_matches(overrun_notice)).once

    orchestrator.send(:run_step, 'p', config, nil)
  end

  # Several robots: the over-budget robot's answer is shown labelled with
  # its robot and model; the step still fails, so the others are not shown.
  def test_multi_model_step_labels_the_recovered_answer
    over = real_robot(name: 'Ace', token_budget: 10, answer: 'Ace answer.', model: 'gpt-4o')
    orchestrator, config = pipeline(crew_of(over, real_robot(name: 'Bo', answer: 'Bo answer.')))
    AIA.stubs(:chat?).returns(false)
    @ui.expects(:display_ai_response).with("**Ace** [gpt-4o]:\nAce answer.").once
    @ui.expects(:display_ai_response).with(regexp_matches(/Bo answer/)).never
    @tracker.expects(:record_turn).with(has_entries(model: 'gpt-4o', input: 'hello')).once

    error = assert_raises(AIA::LLMError) { orchestrator.send(:run_step, 'p', config, nil) }
    assert_match(/Ace: Token budget reached/, error.message)
  end

  def test_pipeline_step_in_chat_still_names_other_errors
    failing = real_robot(error: RobotLab::InferenceError.new('API request failed: 500'))
    orchestrator, config = pipeline(AIA::RobotFactory.build_crew(failing))
    AIA.stubs(:chat?).returns(true)
    @ui.expects(:display_info).with("LLM error in prompt 'p': Tobor: RobotLab::InferenceError: API request failed: 500").once

    orchestrator.send(:run_step, 'p', config, nil)
  end

  # --- chat: chief turn (the real ChatLoop#run_turn) ----------------------------------

  def test_chat_turn_reports_the_guard_and_skips_the_generic_error
    chat_loop, runner = chat_loop_with_runner(AIA::RobotFactory.build_crew(real_robot))
    runner.stubs(:run).raises(RobotLab::ToolLoopError.new(TOOL_LOOP))
    @ui.expects(:display_info).with(regexp_matches(/Error communicating/)).never
    @ui.expects(:display_info).with(regexp_matches(/\ATobor: Tool-call limit reached/)).once

    chat_loop.send(:run_turn, 'go')
  end

  def test_chat_turn_still_reports_unrelated_errors
    chat_loop, runner = chat_loop_with_runner(AIA::RobotFactory.build_crew(real_robot))
    runner.stubs(:run).raises(RobotLab::InferenceError.new('API request failed: 500'))
    @ui.expects(:display_info).with('Error communicating with AI: RobotLab::InferenceError: API request failed: 500')

    chat_loop.send(:run_turn, 'go')
    assert_empty AIA::GuardMonitor.drain
  end

  def test_chat_turn_presents_and_records_the_answer_that_crossed_the_budget
    crew = AIA::RobotFactory.build_crew(real_robot(token_budget: 10, answer: 'The answer.'))
    chat_loop, = chat_loop_with_runner(crew, runner: AIA::StreamingRunner.new)
    @ui.expects(:display_ai_response).with('The answer.').once
    @tracker.expects(:record_turn).with(has_entries(input: 'go', result: instance_of(RobotLab::RobotResult))).once
    @ui.expects(:display_info).with(regexp_matches(overrun_notice)).once

    capture_io { chat_loop.send(:run_turn, 'go') }

    assert_equal 1, crew.memory.data.turn_count
  end

  def test_initial_context_reports_guard_notices
    Tempfile.create('context') do |file|
      file.write('context text')
      file.flush
      crew = AIA::RobotFactory.build_crew(real_robot(token_budget: 10))
      chat_loop, = chat_loop_with_runner(crew, runner: AIA::StreamingRunner.new)
      AIA.config.context_files = [file.path]
      @ui.expects(:display_info).with(regexp_matches(overrun_notice)).once

      capture_io { chat_loop.send(:process_initial_context, false) }
    end
  end

  # /model asks the old chief for a summary; a guard stop there is shown
  # straight after the directive, not after the user's next turn.
  def test_guard_notices_from_a_directive_are_shown_after_it
    directives = stub('directive_processor', directive?: true, state_setting?: false)
    directives.stubs(:process).with do
      AIA::GuardMonitor.handled?(RobotLab::BudgetExceeded.new('budget exceeded for tokens: 30 > 10'), real_robot)
    end.returns('')
    chat_loop, runner = chat_loop_with_runner(AIA::RobotFactory.build_crew(real_robot), directives: directives)
    runner.expects(:run).never
    @ui.expects(:display_info).with(regexp_matches(/\ATobor: Budget reached/)).once

    chat_loop.send(:process_input, '/model gpt-4o')

    assert_empty AIA::GuardMonitor.drain
  end

  def test_an_invalid_robot_setting_from_a_sync_is_one_line_and_the_turn_goes_on
    sync = stub('robot_sync')
    sync.stubs(:call).raises(AIA::ConfigurationError, 'robot.max_tool_rounds must be a positive whole number, got -3')
    chat_loop, runner = chat_loop_with_runner(AIA::RobotFactory.build_crew(real_robot), robot_sync: sync)
    runner.stubs(:run).returns([nil, nil, 0.1])
    @ui.expects(:display_info).with('Error: robot.max_tool_rounds must be a positive whole number, got -3').once

    chat_loop.send(:process_input, 'hello')
  end

  # --- the advised recovery: /config robot.token_budget, then /model --------------------

  def test_raising_the_budget_and_switching_models_keeps_the_conversation
    config = live_config(token_budget: 10)
    old_crew = AIA::RobotFactory.build(config)
    stub_ask(old_crew.chief)
    AIA.client = old_crew
    assert_raises(RobotLab::InferenceError) { old_crew.chief.run('What is 2 + 2?') }
    assert_match(%r{Raise robot\.token_budget with /config, then /model}, AIA::GuardMonitor.drain.first)

    directives = AIA::ConfigurationDirectives.new
    _, err = capture_io do
      directives.config(['robot.token_budget', '1000'])
      directives.model(['gpt-4o-mini'])
    end

    new_chief = AIA.client.chief
    refute_same old_crew.chief, new_chief
    assert_includes err, 'Note: Tobor has no budget left to summarize the conversation; ' \
                         'carried the 2 earlier messages over as alternating text turns.'
    assert_equal %i[system user assistant], new_chief.messages.map(&:role)
    assert_equal ['What is 2 + 2?', 'hi'], new_chief.messages.drop(1).map(&:content)
    assert_equal({ tokens: 1000 }, new_chief.budget_ledger.limits)

    stub_ask(new_chief)
    assert_equal 'hi', new_chief.run('And 3 + 3?').reply
    assert_empty AIA::GuardMonitor.drain
  ensure
    AIA.client = nil
  end

  # The summary /model asks for is what crosses the old chief's budget: the
  # summary was written and is used, and no "/model to rebuild" advice is
  # left behind -- the crew was just rebuilt.
  def test_a_summary_that_crosses_the_old_budget_is_still_used
    old_chief = real_robot(token_budget: 30, answer: 'the gist')
    old_chief.run('What is 2 + 2?')
    injected = []
    new_robot = Object.new
    new_robot.define_singleton_method(:run) { |prompt, **| injected << prompt }

    _, err = capture_io { AIA::HistoryTransfer.summarize_history(old_chief, new_robot) }

    assert_empty err
    assert_equal ['Context from previous conversation: the gist'], injected
    assert_empty AIA::GuardMonitor.drain
    assert_raises(RobotLab::BudgetExceeded) { old_chief.run('more') } # it did cross the budget
  end

  def test_rebuilding_the_client_drops_the_cached_foreman
    require_relative '../../lib/aia/tools/delegate_to_foreman_tool'
    config = live_config
    AIA::DelegateToForemanTool.instance_variable_set(:@foreman, :stale_foreman)

    AIA::RobotFactory.rebuild(config)

    assert_nil AIA::DelegateToForemanTool.instance_variable_get(:@foreman)
  ensure
    AIA::DelegateToForemanTool.reset!
  end

  # --- chat: @mention -------------------------------------------------------------

  def test_mention_turn_reports_the_guard_once
    runner = stub('streaming_runner')
    runner.stubs(:run).raises(RobotLab::BudgetExceeded.new('budget exceeded for cost: 0.6 > 0.5'))
    router = AIA::MentionRouter.new(ui_presenter: @ui, tracker: @tracker, streaming_runner: runner)
    bot = real_robot(name: 'Ace')
    @ui.expects(:display_info).with(regexp_matches(/Error from/)).never

    router.send(:run_streamed, bot, 'hi')

    assert_match(/\AAce: Budget reached/, AIA::GuardMonitor.drain.first)
  end

  def test_mention_turn_shows_the_answer_that_crossed_the_budget
    stub_config
    router = AIA::MentionRouter.new(ui_presenter: @ui, tracker: @tracker, streaming_runner: AIA::StreamingRunner.new)
    @tracker.expects(:record_turn).with(has_entries(input: 'q', result: instance_of(RobotLab::RobotResult))).once
    @ui.expects(:display_ai_response).with(regexp_matches(/The answer\./)).once

    content = nil
    capture_io { content = router.send(:run_streamed, real_robot(token_budget: 10, answer: 'The answer.'), 'q') }

    assert_equal 'The answer.', content
    assert_match overrun_notice, AIA::GuardMonitor.drain.first
  end

  def test_concurrent_mention_shows_the_answer_that_crossed_the_budget
    stub_config
    router = AIA::MentionRouter.new(ui_presenter: @ui, tracker: @tracker, streaming_runner: nil)
    bot = real_robot(token_budget: 10, answer: 'The answer.')
    _, result, elapsed, error = router.send(:run_member, bot, 'q')
    @ui.expects(:display_ai_response).with(regexp_matches(/\*\*Tobor\*\*.*\nThe answer\./m)).once
    @ui.expects(:display_info).with(regexp_matches(/Error from/)).never

    router.send(:render_member, 'q', bot, result, elapsed, error)

    assert_match overrun_notice, AIA::GuardMonitor.drain.first
  end

  def test_concurrent_mention_reports_other_errors
    router = AIA::MentionRouter.new(ui_presenter: @ui, tracker: @tracker, streaming_runner: nil)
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

  def test_debate_whose_robots_are_all_stopped_ends_the_turn
    handler = special_mode(:debate, crew_of(exhausted_robot('Ace'), exhausted_robot('Bo')))
    @ui.expects(:display_info).with(regexp_matches(/Falling back/)).never

    assert handler.handle('topic')
    notices = AIA::GuardMonitor.drain
    assert_equal %w[Ace Bo], notices.map { it[/\A\w+/] }.sort
  end

  def test_debate_collapses_a_robots_repeated_stops_into_one_notice
    ace = real_robot(name: 'Ace', answer: 'Same view every round.')
    handler = special_mode(:debate, crew_of(ace, exhausted_robot('Bo')))
    stops = AIA::GuardMonitor.stops

    assert handler.handle('topic')

    assert_operator AIA::GuardMonitor.stops - stops, :>=, 2 # Bo refused in every round
    assert_equal 1, AIA::GuardMonitor.drain.size
  end

  def test_decompose_whose_sub_tasks_are_all_stopped_ends_the_turn
    AIA::PromptDecomposer.any_instance.stubs(:decompose).returns(%w[one two])
    handler = special_mode(:decompose, exhausted_robot('Tobor'))
    @ui.expects(:display_info).with(regexp_matches(/Falling back/)).never

    assert handler.handle('big task')
    assert_equal 1, AIA::GuardMonitor.drain.size
  end

  def test_decompose_whose_probe_is_stopped_ends_the_turn
    handler = special_mode(:decompose, real_robot)
    live_config
    RobotLab::Robot.any_instance.stubs(:ask).raises(RobotLab::BudgetExceeded.new('budget exceeded for tokens: 30 > 10'))
    @ui.expects(:display_info).with(regexp_matches(/Running normally/)).never

    assert handler.handle('big task')
  end

  def test_orchestration_ended_by_a_guard_stop_shows_no_failure
    require_relative '../../lib/aia/layered_orchestrator'
    handler = special_mode(:orchestrate, real_robot)
    AIA::LayeredOrchestrator.any_instance.stubs(:handle).with do
      AIA::GuardMonitor.handled?(RobotLab::BudgetExceeded.new('budget exceeded for tokens: 30 > 10'), nil)
    end.raises(AIA::Error, 'no layer produced a result')
    @ui.expects(:display_info).with(regexp_matches(/Orchestration failed/)).never

    assert handler.handle('build it')
    assert_equal 1, AIA::GuardMonitor.drain.size
  end

  private

  def crew_of(*robots)
    RobotLab.create_network(name: 'aia-crew') do
      robots.each { |robot| task robot.name.to_sym, robot, depends_on: :none }
    end
  end

  def special_mode(mode, robot)
    stub_config
    turn_state = AIA::TurnState.new
    turn_state.request(mode)
    AIA.stubs(:turn_state).returns(turn_state)
    AIA::SpecialModeHandler.new(robot: robot, ui_presenter: @ui, tracker: @tracker)
  end

  def stub_config
    config = OpenStruct.new(
      flags: OpenStruct.new(tokens: false, thinking: false), models: [OpenStruct.new(name: 'gpt-4o-mini', internal_id: 'gpt-4o-mini')],
      output: OpenStruct.new(file: nil), max_tools: nil
    )
    AIA.stubs(:config).returns(config)
    AIA.stubs(:speak?).returns(false)
    config
  end

  # A full configuration that builds real robots offline (gpt-4o-mini, no
  # MCP, no tools), with +guards+ in its robot: section.
  def live_config(**guards)
    config = AIA::Config.new
    config.models = AIA::Config::TO_MODEL_SPECS.call(['gpt-4o-mini'])
    config.flags.no_mcp = true
    config.loaded_tools = []
    config.model_switch_history = 'summarize'
    guards.each { |key, value| config.robot[key] = value }
    AIA.stubs(:config).returns(config)
    AIA.stubs(:mcp_manager).returns(nil)
    AIA::ToolLoader.stubs(:filtered_tools).returns([])
    config
  end

  # Give an already built robot the offline LLM call of #real_robot.
  def stub_ask(robot)
    robot.define_singleton_method(:ask) do |prompt = nil, *, **|
      chat.add_message(role: :user, content: prompt.to_s)
      reply = RubyLLM::Message.new(role: :assistant, content: 'hi', input_tokens: 20, output_tokens: 5)
      chat.add_message(reply)
      reply
    end
  end

  def pipeline(robot)
    config = OpenStruct.new(
      flags: OpenStruct.new(chat: false, tokens: false), models: [OpenStruct.new(name: 'gpt-4o-mini')],
      pipeline: [], context_files: [], prompts: OpenStruct.new(role: nil, skills: []),
      output: OpenStruct.new(file: nil), mcp_servers: []
    )
    AIA.stubs(:config).returns(config)
    AIA.stubs(:turn_state).returns(AIA::TurnState.new)
    AIA.stubs(:speak?).returns(false)
    prompt_handler = stub('prompt_handler', fetch_prompt: stub(to_s: 'hello', parameters: nil))
    orchestrator = AIA::PipelineOrchestrator.new(
      robot: robot, prompt_handler: prompt_handler, input_collector: nil,
      ui_presenter: @ui, session_tracker: @tracker
    )
    @ui.stubs(:with_spinner).yields
    [orchestrator, config]
  end

  # A ChatLoop on +crew+ whose StreamingRunner is +runner+ (a stub by default).
  def chat_loop_with_runner(crew, runner: stub('streaming_runner'), directives: nil, robot_sync: nil)
    AIA::StreamingRunner.stubs(:new).returns(runner)
    config = stub_config
    config.tool_filter = nil
    config.pipeline = []
    config.flags.consensus = false
    config.context_files = []
    AIA.stubs(:turn_state).returns(AIA::TurnState.new)
    chat_loop = AIA::ChatLoop.new(crew, @ui, directives, session_tracker: @tracker, robot_sync: robot_sync)
    [chat_loop, runner]
  end
end
