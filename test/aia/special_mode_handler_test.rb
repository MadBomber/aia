# frozen_string_literal: true

# test/aia/special_mode_handler_test.rb
#
# Tests for SpecialModeHandler: TurnState flag dispatch for
# /verify, /decompose, /concurrent, /debate, /delegate, /spawn modes.

require_relative '../test_helper'
require_relative '../../lib/aia'
require_relative '../../lib/aia/verification_network'
require_relative '../../lib/aia/prompt_decomposer'

class SpecialModeHandlerTest < Minitest::Test
  def setup
    @ui = mock('ui_presenter')
    @ui.stubs(:display_info)
    @ui.stubs(:display_ai_response)
    @ui.stubs(:display_separator)

    @tracker = mock('tracker')
    @tracker.stubs(:record_turn)

    @robot = mock('robot')
    @robot.stubs(:is_a?).returns(false)

    @config = OpenStruct.new(
      models: [OpenStruct.new(name: 'gpt-4o')],
      output: OpenStruct.new(file: nil),
      mcp_servers: [],
      flags: OpenStruct.new(tokens: false)
    )
    AIA.stubs(:config).returns(@config)
    AIA.stubs(:task_coordinator).returns(nil)
    AIA.turn_state = AIA::TurnState.new

    @handler = AIA::SpecialModeHandler.new(
      robot: @robot,
      ui_presenter: @ui,
      tracker: @tracker
    )
  end

  # --- handle returns false when no flags set ---

  def test_handle_returns_false_when_no_flags_set
    assert_equal false, @handler.handle("hello")
  end

  # --- force_verify ---

  def test_handle_dispatches_to_verification
    AIA.turn_state.request(:verify)

    # Stub VerificationNetwork.build to return a mock network
    network = mock('network')
    result = mock('result')
    result.stubs(:reply).returns('verified answer')

    network.expects(:run).with(message: "test prompt", mcp: :inherit, tools: :inherit).returns(result)
    AIA::VerificationNetwork.stubs(:build).returns(network)
    @ui.stubs(:with_spinner).yields.returns(result)

    assert_equal true, @handler.handle("test prompt")
    assert_equal false, AIA.turn_state.force_verify
  end

  def test_verification_passes_delta_to_network
    AIA.turn_state.request(:verify, delta: 0.25)
    network = mock('network')
    result = mock('result')
    result.stubs(:reply).returns('ok')
    network.stubs(:run).returns(result)
    AIA::VerificationNetwork.expects(:build).with(anything, has_entries(temperature_delta: 0.25)).returns(network)
    @ui.stubs(:with_spinner).yields.returns(result)

    assert_equal true, @handler.handle("q")
    assert_nil AIA.turn_state.verify_delta
  end

  # The gate found the two answers in agreement, so the reconciler never ran.
  def test_verification_that_agreed_shows_the_first_answer_and_says_so
    AIA.turn_state.request(:verify)
    gate = stub(outcome: AIA::VerificationGate::Outcome.compared(0.987, true))
    answer = RobotLab::RobotResult.new(robot_name: 'verifier-a',
                                       output: [RobotLab::TextMessage.new(role: 'assistant', content: 'Canberra.')])
    result = SimpleFlow::Result.new(:ok, context: { 'verifier-a': answer, 'verifier-b': answer })
    network = stub(run: result)
    AIA::VerificationNetwork.stubs(:gate).returns(gate)
    AIA::VerificationNetwork.expects(:build).with(@config, has_entries(gate: gate)).returns(network)
    @ui.stubs(:with_spinner).yields.returns(result)
    @ui.expects(:display_info).with('The two answers agree (similarity 0.99); reconciliation skipped.')
    @ui.expects(:display_ai_response).with('Canberra.')
    @tracker.expects(:record_turn).with(model: 'gpt-4o', input: 'q', result: result)

    assert @handler.handle('q')
  end

  def test_verification_that_did_not_agree_presents_the_whole_network
    AIA.turn_state.request(:verify)
    result = mock('result')
    result.stubs(:reply).returns('reconciled')
    AIA::VerificationNetwork.stubs(:gate).returns(stub(outcome: AIA::VerificationGate::Outcome.compared(0.4, false)))
    AIA::VerificationNetwork.stubs(:build).returns(stub(run: result))
    @ui.stubs(:with_spinner).yields.returns(result)
    @ui.expects(:display_ai_response).with('reconciled')
    @tracker.expects(:record_turn).with(has_entries(input: 'q', result: result))

    assert @handler.handle('q')
  end

  def test_verification_clears_flag
    AIA.turn_state.request(:verify)

    AIA::VerificationNetwork.stubs(:build).raises(StandardError.new("test error"))

    @handler.handle("test prompt")

    assert_equal false, AIA.turn_state.force_verify
  end

  # --- force_decompose ---

  def test_handle_dispatches_to_decomposition
    AIA.turn_state.request(:decompose)

    decomposer = mock('decomposer')
    decomposer.stubs(:decompose).returns(%w[subtask1 subtask2])
    sub_result = mock('sub_result')
    sub_result.stubs(:reply).returns('sub answer')
    decomposer.stubs(:synthesize).returns(sub_result)

    AIA::PromptDecomposer.stubs(:new).returns(decomposer)
    @robot.stubs(:run).returns(sub_result)

    assert_equal true, @handler.handle("complex prompt")
    assert_equal false, AIA.turn_state.force_decompose
  end

  def test_decomposition_clears_flag
    AIA.turn_state.request(:decompose)

    decomposer = mock('decomposer')
    decomposer.stubs(:decompose).raises(StandardError.new("decompose error"))
    AIA::PromptDecomposer.stubs(:new).returns(decomposer)

    @handler.handle("test")

    assert_equal false, AIA.turn_state.force_decompose
  end

  def test_decomposition_returns_false_when_no_subtasks
    AIA.turn_state.request(:decompose)

    decomposer = mock('decomposer')
    decomposer.stubs(:decompose).returns([])
    AIA::PromptDecomposer.stubs(:new).returns(decomposer)

    assert_equal false, @handler.handle("simple prompt")
  end

  def test_subtask_failure_does_not_abort_decomposition
    AIA.turn_state.request(:decompose)

    sub_result = mock('sub_result')
    sub_result.stubs(:reply).returns('good answer')

    decomposer = mock('decomposer')
    decomposer.stubs(:decompose).returns(%w[task_fail task_ok])
    decomposer.stubs(:synthesize).returns(sub_result)
    AIA::PromptDecomposer.stubs(:new).returns(decomposer)

    @robot.stubs(:run).with('task_fail', mcp: :inherit, tools: :inherit)
          .raises(RuntimeError, "task_fail timed out")
    @robot.stubs(:run).with('task_ok', mcp: :inherit, tools: :inherit)
          .returns(sub_result)

    # One subtask failed but the other succeeded — should still return true
    assert_equal true, @handler.handle("complex prompt")
  end

  def test_subtask_failure_excludes_nil_from_synthesis
    AIA.turn_state.request(:decompose)

    sub_result = mock('sub_result')
    sub_result.stubs(:reply).returns('good answer')

    final_result = mock('final_result')
    final_result.stubs(:reply).returns('synthesized')

    decomposer = mock('decomposer')
    decomposer.stubs(:decompose).returns(%w[task_fail task_ok])
    # synthesize must receive only the non-nil result
    decomposer.expects(:synthesize).with('multi-part question', ['good answer'])
              .returns(final_result)
    AIA::PromptDecomposer.stubs(:new).returns(decomposer)

    @robot.stubs(:run).with('task_fail', mcp: :inherit, tools: :inherit)
          .raises(RuntimeError, "failed")
    @robot.stubs(:run).with('task_ok', mcp: :inherit, tools: :inherit)
          .returns(sub_result)

    assert_equal true, @handler.handle("multi-part question")
  end

  def test_all_subtasks_failing_returns_false
    AIA.turn_state.request(:decompose)

    decomposer = mock('decomposer')
    decomposer.stubs(:decompose).returns(%w[task_a task_b])
    AIA::PromptDecomposer.stubs(:new).returns(decomposer)
    @robot.stubs(:run).raises(RuntimeError, "every task failed")

    assert_equal false, @handler.handle("complex prompt")
    assert_equal false, AIA.turn_state.force_decompose
  end

  def test_concurrent_subtasks_all_complete
    AIA.turn_state.request(:decompose)

    result_a = mock('result_a')
    result_a.stubs(:reply).returns('answer_a')
    result_b = mock('result_b')
    result_b.stubs(:reply).returns('answer_b')
    result_c = mock('result_c')
    result_c.stubs(:reply).returns('answer_c')
    final    = mock('final')
    final.stubs(:reply).returns('synthesized all')

    decomposer = mock('decomposer')
    decomposer.stubs(:decompose).returns(%w[task_a task_b task_c])
    decomposer.stubs(:synthesize).returns(final)
    AIA::PromptDecomposer.stubs(:new).returns(decomposer)

    @robot.stubs(:run).with('task_a', mcp: :inherit, tools: :inherit).returns(result_a)
    @robot.stubs(:run).with('task_b', mcp: :inherit, tools: :inherit).returns(result_b)
    @robot.stubs(:run).with('task_c', mcp: :inherit, tools: :inherit).returns(result_c)

    assert_equal true, @handler.handle("multi-part prompt")
  end

  # --- force_concurrent_mcp ---

  def test_handle_dispatches_to_concurrent_mcp
    @config.mcp_servers = [{ name: 'a' }, { name: 'b' }]
    AIA.turn_state.request(:concurrent_mcp)

    discovery = mock('discovery')
    discovery.stubs(:discover).returns([{ name: 'a' }, { name: 'b' }])
    AIA::MCPDiscovery.stubs(:new).returns(discovery)

    grouper = mock('grouper')
    grouper.stubs(:group).returns([[{ name: 'a' }], [{ name: 'b' }]])
    AIA::MCPGrouper.stubs(:new).returns(grouper)

    network = mock('network')
    result = mock('result')
    result.stubs(:reply).returns('concurrent result')

    network.expects(:run).with(message: "test prompt", mcp: :inherit, tools: :inherit).returns(result)
    AIA::RobotFactory.stubs(:build_concurrent_mcp_network).returns(network)
    @ui.stubs(:with_spinner).yields.returns(result)

    assert_equal true, @handler.handle("test prompt")
    assert_equal false, AIA.turn_state.force_concurrent_mcp
  end

  def test_concurrent_mcp_honors_the_configured_threshold_in_chat
    @config.mcp_servers = [{ name: 'a' }, { name: 'b' }]
    @config.concurrency = OpenStruct.new(threshold: 3)
    AIA.turn_state.request(:concurrent_mcp)

    discovery = mock('discovery')
    discovery.stubs(:discover).returns([{ name: 'a' }, { name: 'b' }])
    AIA::MCPDiscovery.stubs(:new).returns(discovery)
    AIA::RobotFactory.expects(:build_concurrent_mcp_network).never

    assert_equal false, @handler.handle("test prompt")
  end

  def test_concurrent_mcp_returns_false_with_single_server
    @config.mcp_servers = [{ name: 'a' }]
    AIA.turn_state.request(:concurrent_mcp)

    assert_equal false, @handler.handle("test")
  end

  # --- force_debate ---

  def test_handle_dispatches_to_debate
    AIA.turn_state.request(:debate)

    # Pre-populate the lazy ivar with a mock so the accessor returns it.
    debate_handler = mock('debate_handler')
    debate_handler.stubs(:handle).returns("debate result")
    @handler.instance_variable_set(:@debate_handler, debate_handler)

    assert_equal true, @handler.handle("debate topic")
    assert_equal false, AIA.turn_state.force_debate
  end

  # /cost labels the robot runs of a special mode with the mode's name.
  def test_a_modes_runs_are_labelled_with_its_name
    AIA.turn_state.request(:debate)
    seen = nil
    debate_handler = Object.new
    debate_handler.define_singleton_method(:handle) do |_ctx|
      seen = AIA::RunPurpose.current
      "debate result"
    end
    @handler.instance_variable_set(:@debate_handler, debate_handler)

    @handler.handle("debate topic")

    assert_equal 'debate', seen
    assert_nil AIA::RunPurpose.current
  end

  # The debate handler shows each turn live; the returned transcript is saved
  # to --output but not displayed a second time.
  def test_debate_transcript_is_saved_but_not_redisplayed
    AIA.turn_state.request(:debate)
    debate_handler = mock('debate_handler')
    debate_handler.stubs(:handle).returns("debate transcript")
    @handler.instance_variable_set(:@debate_handler, debate_handler)

    @ui.expects(:display_ai_response).never
    @ui.expects(:display_separator).once
    @handler.expects(:output_to_file).with("debate transcript")

    assert_equal true, @handler.handle("debate topic")
  end

  def test_delegate_result_is_still_displayed
    AIA.turn_state.request(:delegate)
    delegate_handler = mock('delegate_handler')
    delegate_handler.stubs(:handle).returns("delegate result")
    @handler.instance_variable_set(:@delegate_handler, delegate_handler)

    @ui.expects(:display_ai_response).with("delegate result").once

    assert_equal true, @handler.handle("task")
  end

  def test_debate_returns_false_when_handler_returns_nil
    AIA.turn_state.request(:debate)

    debate_handler = mock('debate_handler')
    debate_handler.stubs(:handle).returns(nil)
    @handler.instance_variable_set(:@debate_handler, debate_handler)

    assert_equal false, @handler.handle("debate topic")
  end

  def test_debate_clears_flag
    AIA.turn_state.request(:debate)

    debate_handler = mock('debate_handler')
    debate_handler.stubs(:handle).raises(StandardError.new("debate error"))
    @handler.instance_variable_set(:@debate_handler, debate_handler)

    @handler.handle("topic")

    assert_equal false, AIA.turn_state.force_debate
  end

  # --- force_delegate ---

  def test_handle_dispatches_to_delegation
    AIA.turn_state.request(:delegate)

    delegate_handler = mock('delegate_handler')
    delegate_handler.stubs(:handle).returns("delegation result")
    @handler.instance_variable_set(:@delegate_handler, delegate_handler)

    assert_equal true, @handler.handle("delegate task")
    assert_equal false, AIA.turn_state.force_delegate
  end

  def test_delegation_returns_false_when_handler_returns_nil
    AIA.turn_state.request(:delegate)

    delegate_handler = mock('delegate_handler')
    delegate_handler.stubs(:handle).returns(nil)
    @handler.instance_variable_set(:@delegate_handler, delegate_handler)

    assert_equal false, @handler.handle("delegate task")
  end

  def test_delegation_clears_flag
    AIA.turn_state.request(:delegate)

    delegate_handler = mock('delegate_handler')
    delegate_handler.stubs(:handle).raises(StandardError.new("delegate error"))
    @handler.instance_variable_set(:@delegate_handler, delegate_handler)

    @handler.handle("task")

    assert_equal false, AIA.turn_state.force_delegate
  end

  # --- force_spawn ---

  def test_handle_dispatches_to_spawn
    AIA.turn_state.request(:spawn, type: 'security_expert')

    spawn_handler = mock('spawn_handler')
    spawn_handler.stubs(:handle).returns("spawn result")
    @handler.instance_variable_set(:@spawn_handler, spawn_handler)

    assert_equal true, @handler.handle("spawn task")
    assert_equal false, AIA.turn_state.force_spawn
    assert_nil AIA.turn_state.spawn_type
  end

  def test_spawn_returns_false_when_handler_returns_nil
    AIA.turn_state.request(:spawn)

    spawn_handler = mock('spawn_handler')
    spawn_handler.stubs(:handle).returns(nil)
    @handler.instance_variable_set(:@spawn_handler, spawn_handler)

    assert_equal false, @handler.handle("spawn task")
  end

  def test_spawn_clears_flag_and_type
    AIA.turn_state.request(:spawn, type: 'analyst')

    spawn_handler = mock('spawn_handler')
    spawn_handler.stubs(:handle).raises(StandardError.new("spawn error"))
    @handler.instance_variable_set(:@spawn_handler, spawn_handler)

    @handler.handle("task")

    assert_equal false, AIA.turn_state.force_spawn
    assert_nil AIA.turn_state.spawn_type
  end

  # --- robot= writer ---

  def test_robot_writer_propagates_to_sub_handlers
    new_robot = mock('new_robot')
    new_robot.stubs(:is_a?).returns(false)

    @handler.robot = new_robot

    assert_equal new_robot, @handler.instance_variable_get(:@robot)
  end

  # --- Priority: verify > decompose > concurrent_mcp > debate > delegate > spawn ---

  def test_handle_consumes_the_mode_so_it_runs_once
    AIA.turn_state.request(:verify)

    network = mock('network')
    result = mock('result')
    result.stubs(:reply).returns('verified')

    network.stubs(:run).with(message: "test", mcp: :inherit, tools: :inherit).returns(result)
    AIA::VerificationNetwork.stubs(:build).returns(network)
    @ui.stubs(:with_spinner).yields.returns(result)

    assert_equal true, @handler.handle("test")
    assert_nil AIA.turn_state.active_mode
    assert_equal false, @handler.handle("test")
  end
end
