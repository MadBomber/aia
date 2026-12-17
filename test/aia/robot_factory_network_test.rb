# frozen_string_literal: true

# test/aia/robot_factory_network_test.rb
#
# Tests for RobotFactory network build modes:
#   - build_parallel_network (multiple models, no consensus)
#   - build_consensus_network (multiple models + synthesizer)
#   - build_pipeline_network (sequential prompt steps)
#   - build_concurrent_mcp_network (MCP server groups + synthesizer)
#   - build routing (build dispatches to correct builder)

require_relative '../test_helper'
require_relative '../../lib/aia'

class RobotFactoryNetworkTest < Minitest::Test
  def setup
    @config = create_multi_model_config
    AIA.stubs(:config).returns(@config)

    # Pre-populate tool cache to skip ObjectSpace scanning
    AIA::ToolLoader.instance_variable_set(:@tool_cache, [])

    # Stub configure_robot_lab to skip logger/provider setup
    AIA::RobotFactory.stubs(:configure_robot_lab)

    # Initialize the namer (used directly when testing NetworkBuilder methods)
    @namer = AIA::RobotNamer.new(first_name: 'Tobor')

    # These tests build real RubyLLM chats but never call an API. Skip the
    # provider credential check so they pass without API keys in ENV.
    RubyLLM::Provider.any_instance.stubs(:ensure_configured!)

    # Every model here is claude_code/<model> (haiku-5.5, sonnet-5.5, opus-5.5).
    # The provider accepts any model id, so model resolution never consults
    # ruby_llm's registry or the API keys in the developer's ENV.
  end

  def teardown
    AIA::ToolLoader.clear_cache!
    # Ensure no @namer class-level state leaks to other tests
    AIA::RobotFactory.remove_instance_variable(:@namer) if AIA::RobotFactory.instance_variable_defined?(:@namer)
    super
  end

  # =========================================================================
  # build_parallel_network
  # =========================================================================

  def test_parallel_network_returns_a_network
    network = AIA::NetworkBuilder.build_parallel_network(@config, @namer)

    assert_instance_of RobotLab::Network, network
  end

  def test_parallel_network_named_aia_parallel
    network = AIA::NetworkBuilder.build_parallel_network(@config, @namer)

    assert_equal "aia-parallel", network.name
  end

  def test_parallel_network_has_one_robot_per_model
    network = AIA::NetworkBuilder.build_parallel_network(@config, @namer)

    assert_equal 2, network.robots.size
  end

  def test_parallel_network_builds_a_run_config_per_model
    AIA::RobotFactory.stubs(:model_supports_temperature?).with { |spec| spec.name == 'haiku-5.5' }.returns(true)
    AIA::RobotFactory.stubs(:model_supports_temperature?).with { |spec| spec.name == 'sonnet-5.5' }.returns(false)

    network = AIA::NetworkBuilder.build_parallel_network(@config, @namer)
    temps = network.robots.values.map { |robot| robot.config.to_h[:temperature] }

    assert_equal [@config.llm.temperature, nil], temps
  end

  def test_parallel_network_robots_use_correct_models
    network = AIA::NetworkBuilder.build_parallel_network(@config, @namer)

    models = network.robots.values.map(&:model)
    assert_includes models, 'haiku-5.5'
    assert_includes models, 'sonnet-5.5'
  end

  def test_parallel_network_robots_have_identity_prompts
    network = AIA::NetworkBuilder.build_parallel_network(@config, @namer)

    network.robots.each_value do |robot|
      prompt = robot.system_prompt
      assert_match(/You are .+, powered by/, prompt,
                   "Robot #{robot.name} should have an identity prompt")
      assert_match(/You are part of a team/, prompt,
                   "Robot #{robot.name} should know about the team")
    end
  end

  def test_parallel_network_robots_see_full_roster
    network = AIA::NetworkBuilder.build_parallel_network(@config, @namer)

    network.robots.each_value do |robot|
      prompt = robot.system_prompt
      assert_match(/haiku-5\.5 \(claude_code\)/, prompt, "Roster should include haiku-5.5 (claude_code)")
      assert_match(/sonnet-5\.5 \(claude_code\)/, prompt, "Roster should include sonnet-5.5 (claude_code)")
    end
  end

  def test_parallel_network_has_no_synthesizer
    network = AIA::NetworkBuilder.build_parallel_network(@config, @namer)

    weaver = network.robots.values.find { |r| r.name == "Weaver" }
    assert_nil weaver, "Parallel network should not have a synthesizer"
  end

  # =========================================================================
  # build_consensus_network
  # =========================================================================

  def test_consensus_network_returns_a_network
    network = AIA::NetworkBuilder.build_consensus_network(@config, @namer)

    assert_instance_of RobotLab::Network, network
  end

  def test_consensus_network_named_aia_consensus
    network = AIA::NetworkBuilder.build_consensus_network(@config, @namer)

    assert_equal "aia-consensus", network.name
  end

  def test_consensus_network_has_models_plus_synthesizer
    network = AIA::NetworkBuilder.build_consensus_network(@config, @namer)

    # 2 models + 1 synthesizer = 3
    assert_equal 3, network.robots.size
  end

  def test_consensus_network_has_weaver_synthesizer
    network = AIA::NetworkBuilder.build_consensus_network(@config, @namer)

    weaver = network.robots.values.find { |r| r.name == "Weaver" }
    refute_nil weaver, "Consensus network must have a Weaver synthesizer"
  end

  def test_consensus_synthesizer_has_merge_prompt
    network = AIA::NetworkBuilder.build_consensus_network(@config, @namer)

    weaver = network.robots.values.find { |r| r.name == "Weaver" }
    assert_match(/synthesizer/i, weaver.system_prompt)
    assert_match(/unified.*coherent|coherent.*unified/i, weaver.system_prompt)
  end

  def test_consensus_synthesizer_uses_primary_model
    network = AIA::NetworkBuilder.build_consensus_network(@config, @namer)

    weaver = network.robots.values.find { |r| r.name == "Weaver" }
    assert_equal @config.models.first.name, weaver.model
  end

  def test_consensus_network_robots_have_identity_prompts
    network = AIA::NetworkBuilder.build_consensus_network(@config, @namer)

    non_weaver = network.robots.values.reject { |r| r.name == "Weaver" }
    non_weaver.each do |robot|
      assert_match(/You are part of a team/, robot.system_prompt,
                   "Robot #{robot.name} should know about the team")
    end
  end

  # =========================================================================
  # build_pipeline_network
  # =========================================================================

  def test_pipeline_network_returns_a_network
    config = create_pipeline_config
    network = AIA::NetworkBuilder.build_pipeline_network(config, @namer)

    assert_instance_of RobotLab::Network, network
  end

  def test_pipeline_network_named_aia_pipeline
    config = create_pipeline_config
    network = AIA::NetworkBuilder.build_pipeline_network(config, @namer)

    assert_equal "aia-pipeline", network.name
  end

  def test_pipeline_network_has_one_robot_per_step
    config = create_pipeline_config
    network = AIA::NetworkBuilder.build_pipeline_network(config, @namer)

    assert_equal 3, network.robots.size
  end

  def test_pipeline_network_all_robots_use_same_model
    config = create_pipeline_config
    network = AIA::NetworkBuilder.build_pipeline_network(config, @namer)

    models = network.robots.values.map(&:model).uniq
    assert_equal 1, models.size, "All pipeline robots should use the same model"
    assert_equal 'opus-5.5', models.first
  end

  def test_pipeline_with_single_step
    config = create_pipeline_config(prompts: ['analyze'])
    network = AIA::NetworkBuilder.build_pipeline_network(config, @namer)

    assert_equal 1, network.robots.size
  end

  # =========================================================================
  # build_concurrent_mcp_network
  # =========================================================================

  def test_concurrent_mcp_network_returns_a_network
    server_groups = [
      [{ name: 'db_server', transport: { type: 'stdio', command: 'db' } }],
      [{ name: 'api_server', transport: { type: 'stdio', command: 'api' } }]
    ]

    network = AIA::RobotFactory.build_concurrent_mcp_network(@config, server_groups)

    assert_instance_of RobotLab::Network, network
  end

  def test_concurrent_mcp_network_named_aia_concurrent_mcp
    server_groups = [
      [{ name: 'group1', transport: { type: 'stdio', command: 'g1' } }],
      [{ name: 'group2', transport: { type: 'stdio', command: 'g2' } }]
    ]

    network = AIA::RobotFactory.build_concurrent_mcp_network(@config, server_groups)

    assert_equal "aia-concurrent-mcp", network.name
  end

  def test_concurrent_mcp_network_has_workers_plus_synthesizer
    server_groups = [
      [{ name: 'group1', transport: { type: 'stdio', command: 'g1' } }],
      [{ name: 'group2', transport: { type: 'stdio', command: 'g2' } }],
      [{ name: 'group3', transport: { type: 'stdio', command: 'g3' } }]
    ]

    network = AIA::RobotFactory.build_concurrent_mcp_network(@config, server_groups)

    # 3 workers + 1 synthesizer = 4
    assert_equal 4, network.robots.size
  end

  def test_concurrent_mcp_network_has_weaver_synthesizer
    server_groups = [
      [{ name: 'g1', transport: { type: 'stdio', command: 'cmd1' } }],
      [{ name: 'g2', transport: { type: 'stdio', command: 'cmd2' } }]
    ]

    network = AIA::RobotFactory.build_concurrent_mcp_network(@config, server_groups)

    weaver = network.robots.values.find { |r| r.name == "Weaver" }
    refute_nil weaver, "Concurrent MCP network must have a Weaver synthesizer"
  end

  def test_concurrent_mcp_synthesizer_has_merge_prompt
    server_groups = [
      [{ name: 'g1', transport: { type: 'stdio', command: 'cmd1' } }],
      [{ name: 'g2', transport: { type: 'stdio', command: 'cmd2' } }]
    ]

    network = AIA::RobotFactory.build_concurrent_mcp_network(@config, server_groups)

    weaver = network.robots.values.find { |r| r.name == "Weaver" }
    assert_match(/synthesizer/i, weaver.system_prompt)
    assert_match(/merge/i, weaver.system_prompt)
  end

  # =========================================================================
  # build dispatch routing
  # =========================================================================

  def test_build_routes_single_model_to_one_member_crew
    single_config = create_single_model_config
    AIA.stubs(:config).returns(single_config)

    result = AIA::RobotFactory.build(single_config)

    assert_instance_of RobotLab::Network, result,
                       "Single model should build a one-member crew Network"
    assert_equal "aia-crew", result.name
    assert_equal 1, result.robot_count
    assert_instance_of RobotLab::Robot, result.chief
  end

  def test_build_routes_multi_model_no_consensus_to_parallel
    @config.flags.consensus = false

    result = AIA::RobotFactory.build(@config)

    assert_instance_of RobotLab::Network, result
    assert_equal "aia-parallel", result.name
  end

  def test_build_routes_multi_model_with_consensus_to_consensus
    @config.flags.consensus = true

    result = AIA::RobotFactory.build(@config)

    assert_instance_of RobotLab::Network, result
    assert_equal "aia-consensus", result.name
  end

  def test_build_with_pipeline_and_single_model_builds_crew
    # Pipeline chaining is handled sequentially by PipelineOrchestrator.
    # A single model is wrapped in a one-member crew regardless of pipeline length.
    config = create_pipeline_config
    AIA.stubs(:config).returns(config)

    result = AIA::RobotFactory.build(config)

    assert_instance_of RobotLab::Network, result
    assert_equal "aia-crew", result.name
  end

  def test_build_with_pipeline_and_multi_model_builds_parallel_network
    # When multiple models are configured, multi-model wins regardless of pipeline length.
    # Pipeline sequential execution is still handled by PipelineOrchestrator.
    config = create_pipeline_config
    config.models = [
      OpenStruct.new(name: 'haiku-5.5', role: nil, instance: 1, internal_id: 'claude_code/haiku-5.5', provider: 'claude_code'),
      OpenStruct.new(name: 'sonnet-5.5', role: nil, instance: 1, internal_id: 'claude_code/sonnet-5.5', provider: 'claude_code')
    ]
    AIA.stubs(:config).returns(config)

    result = AIA::RobotFactory.build(config)

    assert_instance_of RobotLab::Network, result
    assert_equal "aia-parallel", result.name,
                 "Multi-model config should build a parallel network when pipeline is also set"
  end

  # =========================================================================
  # initialize_network_memory
  # =========================================================================

  def test_network_memory_initialized_with_session_context
    network = AIA::NetworkBuilder.build_parallel_network(@config, @namer)
    AIA::RobotFactory.send(:initialize_network_memory, network, @config)

    memory = network.memory
    refute_nil memory.data.session_id
    assert_equal 2, memory.data.model_count
    assert_equal %w[haiku-5.5 sonnet-5.5], memory.data.model_names
    assert_equal 0, memory.data.turn_count
  end

  def test_network_memory_mode_parallel_when_no_consensus
    @config.flags.consensus = false
    network = AIA::NetworkBuilder.build_parallel_network(@config, @namer)
    AIA::RobotFactory.send(:initialize_network_memory, network, @config)

    assert_equal :parallel, network.memory.data.mode
  end

  def test_network_memory_mode_consensus_when_consensus_enabled
    @config.flags.consensus = true
    network = AIA::NetworkBuilder.build_consensus_network(@config, @namer)
    AIA::RobotFactory.send(:initialize_network_memory, network, @config)

    assert_equal :consensus, network.memory.data.mode
  end

  # =========================================================================
  # setup_memory_subscriptions
  # =========================================================================

  def test_memory_subscriptions_set_completed_count
    network = AIA::NetworkBuilder.build_parallel_network(@config, @namer)
    AIA::RobotFactory.send(:initialize_network_memory, network, @config)
    AIA::RobotFactory.send(:setup_memory_subscriptions, network, @config)

    assert_equal 0, network.memory.get(:completed_count)
  end

  # =========================================================================
  # build_identity_prompt
  # =========================================================================

  def test_identity_prompt_single_robot
    spec = OpenStruct.new(name: 'haiku-5.5', provider: 'claude_code')
    roster = [{ name: 'Tobor', spec: spec }]

    prompt = AIA::SystemPromptAssembler.build_identity_prompt('Tobor', spec, roster)

    assert_match(/You are Tobor, powered by haiku-5\.5 \(claude_code\)/, prompt)
    refute_match(/team/, prompt, "Single robot should not mention a team")
  end

  def test_identity_prompt_multi_robot_shows_roster
    spec1 = OpenStruct.new(name: 'haiku-5.5', provider: 'claude_code')
    spec2 = OpenStruct.new(name: 'sonnet-5.5', provider: 'claude_code')
    roster = [
      { name: 'Tobor', spec: spec1 },
      { name: 'Spark', spec: spec2 }
    ]

    prompt = AIA::SystemPromptAssembler.build_identity_prompt('Tobor', spec1, roster)

    assert_match(/You are part of a team/, prompt)
    assert_match(/Tobor.*← you/, prompt)
    assert_match(/Spark/, prompt)
    assert_match(/@name mentions/, prompt)
  end

  def test_identity_prompt_includes_provider_when_present
    spec = OpenStruct.new(name: 'llama3', provider: 'ollama')
    roster = [{ name: 'Tobor', spec: spec }]

    prompt = AIA::SystemPromptAssembler.build_identity_prompt('Tobor', spec, roster)

    assert_match(/\(ollama\)/, prompt)
  end

  private

  def create_multi_model_config
    OpenStruct.new(
      models: [
        OpenStruct.new(name: 'haiku-5.5', role: nil, instance: 1, internal_id: 'claude_code/haiku-5.5', provider: 'claude_code'),
        OpenStruct.new(name: 'sonnet-5.5', role: nil, instance: 1, internal_id: 'claude_code/sonnet-5.5', provider: 'claude_code')
      ],
      pipeline: [],
      context_files: [],
      mcp_servers: [],
      mcp_use: [],
      mcp_skip: [],
      require_libs: [],
      loaded_tools: [],
      tool_names: '',
      prompts: OpenStruct.new(
        dir: '/tmp/test_prompts',
        extname: '.md',
        roles_prefix: 'roles',
        roles_dir: '/tmp/test_prompts/roles',
        role: nil,
        system_prompt: nil
      ),
      flags: OpenStruct.new(
        chat: false,
        no_mcp: false,
        debug: false,
        verbose: false,
        consensus: false,
        tokens: false
      ),
      llm: OpenStruct.new(
        temperature: 0.7,
        max_tokens: 2048,
        top_p: 1.0,
        frequency_penalty: 0.0,
        presence_penalty: 0.0
      ),
      tools: OpenStruct.new(
        paths: [],
        allowed: nil,
        rejected: nil
      ),
      output: OpenStruct.new(file: nil, append: false)
    )
  end

  def create_single_model_config
    config = create_multi_model_config
    config.models = [
      OpenStruct.new(name: 'opus-5.5', role: nil, instance: 1, internal_id: 'claude_code/opus-5.5', provider: 'claude_code')
    ]
    config
  end

  def create_pipeline_config(prompts: %w[analyze write review])
    config = create_multi_model_config
    config.models = [
      OpenStruct.new(name: 'opus-5.5', role: nil, instance: 1, internal_id: 'claude_code/opus-5.5', provider: 'claude_code')
    ]
    config.pipeline = prompts
    config
  end
end
