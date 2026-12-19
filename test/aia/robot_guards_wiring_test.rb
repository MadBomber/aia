# frozen_string_literal: true

# test/aia/robot_guards_wiring_test.rb
#
# Every robot aia builds gets the robot: guards. These tests build real
# RobotLab robots (no LLM call is made) through each build path and read the
# guards back from Robot#effective_config.

require_relative '../test_helper'
require_relative '../../lib/aia'
require_relative '../../lib/aia/verification_network'
require_relative '../../lib/aia/prompt_decomposer'
require_relative '../../lib/aia/layered_orchestrator'
require_relative '../../lib/aia/spawn_handler'
require_relative '../../lib/aia/tools/delegate_to_foreman_tool'

class RobotGuardsWiringTest < Minitest::Test
  GUARDS = { max_tool_rounds: 7, doom_loop_threshold: 4, token_budget: 50_000, cost_budget: 0.25 }.freeze

  def setup
    @config = AIA::Config.new
    @config.models = AIA::Config::TO_MODEL_SPECS.call(['gpt-4o-mini'])
    @config.flags.no_mcp = true
    @config.loaded_tools = []
    GUARDS.each { |key, value| @config.robot[key] = value }
    @config.robot.auto_compact = 'context_window'
    AIA.stubs(:config).returns(@config)
    AIA.stubs(:mcp_manager).returns(nil)
    AIA::ToolLoader.stubs(:filtered_tools).returns([])
  end

  def assert_guarded(robot)
    effective = robot.effective_config

    GUARDS.each { |key, value| assert_equal value, effective[key], "#{robot.name}: #{key}" }
    assert_equal :context_window, effective[:auto_compact], "#{robot.name}: auto_compact"
    assert_equal 0.80, effective[:compact_threshold], "#{robot.name}: compact_threshold"
    assert_equal({ tokens: 50_000, cost: 0.25 }, robot.budget_ledger.limits, "#{robot.name}: ledger")
  end

  # --- defaults ---------------------------------------------------------------

  def test_default_config_builds_the_same_run_config_as_before
    config = AIA::Config.new
    config.models = AIA::Config::TO_MODEL_SPECS.call(['gpt-4o-mini'])
    model  = config.models.first
    before = AIA::RobotFactory.llm_params(config, model).merge(AIA::ToolApprover.options(config))
    after  = AIA::RobotFactory.build_run_config(config, model).to_h

    # The approval callbacks are bound to a new ToolApprover on each call.
    callbacks = %i[on_tool_approval on_input_request]
    assert_equal before.keys, after.keys
    assert_equal before.except(*callbacks), after.except(*callbacks)
    assert_empty AIA::RobotFactory.infra_params(config)
    assert_empty AIA::RobotFactory.infra_options(config)
  end

  def test_infra_options_wraps_the_params_in_a_run_config
    options = AIA::RobotFactory.infra_options(@config)

    assert_equal 7, options[:config].max_tool_rounds
  end

  # --- build paths -------------------------------------------------------------

  def test_chief
    assert_guarded AIA::RobotBuilder.build(@config, namer: AIA::RobotNamer.new)
  end

  def test_multi_model_roster_and_synthesizer
    @config.models = AIA::Config::TO_MODEL_SPECS.call(%w[gpt-4o-mini claude-haiku-4-5])
    network = AIA::NetworkBuilder.build_consensus_network(@config, AIA::RobotNamer.new)

    assert_equal 3, network.robots.size
    network.robots.each_value { assert_guarded it }
  end

  def test_crew_recruit
    @config.llm.temperature = 0.3
    @config.llm.top_p = 0.5
    chief = AIA::RobotBuilder.build(@config, namer: AIA::RobotNamer.new)
    crew  = AIA::RobotFactory.build_crew(chief)
    AIA.stubs(:client).returns(crew)

    helper = AIA::Crew.recruit(name: 'helper')
    assert_guarded helper
    assert_equal 0.3, helper.chat.temperature
    assert_equal 32_767, helper.chat.max_output_tokens
    assert_equal 0.5, helper.chat.provider_options[:top_p]
  ensure
    AIA.unstub(:config)
  end

  def test_spawn_specialist
    @config.llm.temperature = 0.4
    @config.llm.max_tokens = 1234
    @config.llm.frequency_penalty = 0.2
    chief = AIA::RobotBuilder.build(@config, namer: AIA::RobotNamer.new)
    crew  = AIA::RobotFactory.build_crew(chief)
    spawned = nil
    chief.define_singleton_method(:spawn) { |**opts| spawned = super(**opts).tap { it.stubs(:run).returns('ok') } }
    handler = AIA::SpawnHandler.new(robot: crew, ui_presenter: stub_everything, tracker: stub_everything)

    handler.handle(AIA::HandlerContext.new(prompt: 'q', specialist_type: 'expert'))

    assert_guarded spawned
    assert_equal 0.4, spawned.chat.temperature
    assert_equal 1234, spawned.chat.max_output_tokens
    assert_equal 0.2, spawned.chat.provider_options[:frequency_penalty]
  ensure
    AIA.unstub(:config)
  end

  def test_verification_robots
    network = AIA::VerificationNetwork.build(@config, temperature_delta: 0.2)

    assert_equal 3, network.robots.size
    network.robots.each_value { assert_guarded it }
  end

  def test_decompose_probe
    assert_guarded AIA::PromptDecomposer.new(nil).send(:build_probe_robot)
  end

  def test_orchestrate_probe
    orchestrator = AIA::LayeredOrchestrator.new(robot: nil, ui_presenter: nil, tracker: nil, build_dir: Dir.pwd)

    assert_guarded orchestrator.send(:build_probe, 'lead')
  end

  def test_foreman
    AIA::DelegateToForemanTool.reset!

    assert_guarded AIA::DelegateToForemanTool.send(:build_foreman)
  ensure
    AIA::DelegateToForemanTool.reset!
  end

  def test_context_window_override_reaches_the_robot_as_a_proc
    @config.robot.context_window = 8192

    robot = AIA::RobotBuilder.build(@config, namer: AIA::RobotNamer.new)

    assert_kind_of Proc, robot.effective_config[:auto_compact]
  end
end
