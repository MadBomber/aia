# frozen_string_literal: true

# test/aia/spawn_handler_test.rb

require_relative '../test_helper'
require_relative '../../lib/aia/spawn_handler'

class SpawnHandlerTest < Minitest::Test
  def setup
    # Spawned specialists get the chief's tools and MCP servers (see chat_crew_fixes_test.rb).
    AIA::Crew.stubs(:chief_local_tools).returns([])
    AIA::Crew.stubs(:chief_mcp).returns({})
    @config = AIA::Config.new
    @config.models = AIA::Config::TO_MODEL_SPECS.call(['gpt-4o-mini'])
    AIA.stubs(:config).returns(@config)
    @turn_state = AIA::TurnState.new
    AIA.stubs(:turn_state).returns(@turn_state)
    AIA.stubs(:task_coordinator).returns(nil)

    @ui = mock('ui_presenter')
    @ui.stubs(:display_info)
    @ui.stubs(:display_ai_response)
    @ui.stubs(:display_separator)

    @tracker = mock('session_tracker')
    @tracker.stubs(:record_turn)
    AIA::ToolApprover.stubs(:options).returns({}) # covered by test_spawn_passes_tool_approval_options
  end

  def teardown
    AIA.unstub(:config)
  end

  def test_spawn_passes_tool_approval_options
    approval = { tool_approval: :approve }
    AIA::ToolApprover.stubs(:options).returns(approval)
    specialist = mock('specialist')
    specialist.stubs(:run).returns(OpenStruct.new(reply: "answer"))
    primary = build_primary
    primary.expects(:spawn).with(name: "helper", system_prompt: "You are helper.",
                                 config: responds_with(:tool_approval, :approve)).returns(specialist)

    handler = AIA::SpawnHandler.new(robot: primary, ui_presenter: @ui, tracker: @tracker)
    spec = { name: "helper", model: nil, provider: nil, system_prompt: nil }

    assert_equal "answer", handler.handle(AIA::HandlerContext.new(prompt: "help me", spawn_spec: spec))
  end

  def test_spawn_with_explicit_type
    specialist = mock('specialist')
    specialist.stubs(:run).returns(OpenStruct.new(reply: "Expert answer here"))

    primary = mock('primary')
    primary.stubs(model: 'gpt-4o-mini', provider: nil)
    primary.stubs(:name).returns("Alice")
    primary.stubs(:respond_to?).with(:bus).returns(false)
    primary.stubs(:bus).returns(nil)
    primary.stubs(:with_bus)
    primary.stubs(:chief).returns(primary)
    primary.stubs(:network?).returns(false)
    primary.expects(:spawn).with(
      name: "security_expert",
      config: instance_of(RobotLab::RunConfig),
      system_prompt: "You are a security_expert specialist. Answer precisely within your domain of expertise."
    ).returns(specialist)

    handler = AIA::SpawnHandler.new(
      robot: primary, ui_presenter: @ui, tracker: @tracker
    )

    result = handler.handle(AIA::HandlerContext.new(prompt: "Is this secure?", specialist_type: "security_expert"))

    assert_equal "Expert answer here", result
  end

  def test_spawn_with_explicit_spec_passes_name_model_provider_and_prompt
    specialist = mock('specialist')
    specialist.stubs(:run).returns(OpenStruct.new(reply: "answer"))

    primary = build_primary
    primary.expects(:spawn).with(
      name: "researcher",
      system_prompt: "You are a careful researcher",
      model: "qwen3.6:latest",
      config: responds_with(:max_tokens, nil),
      provider: "ollama"
    ).returns(specialist)

    handler = AIA::SpawnHandler.new(robot: primary, ui_presenter: @ui, tracker: @tracker)
    spec = { name: "researcher", model: "qwen3.6:latest", provider: "ollama",
             system_prompt: "You are a careful researcher" }

    result = handler.handle(AIA::HandlerContext.new(prompt: "find papers", spawn_spec: spec))

    assert_equal "answer", result
  end

  def test_spawn_with_explicit_spec_inherits_model_when_absent
    specialist = mock('specialist')
    specialist.stubs(:run).returns(OpenStruct.new(reply: "answer"))

    primary = build_primary
    # No model in the spec → spawn called without model/provider so robot_lab
    # inherits the parent's. Default instruction when no system prompt given.
    primary.expects(:spawn).with(name: "helper", system_prompt: "You are helper.",
                                 config: responds_with(:max_tokens, 32_767)).returns(specialist)

    handler = AIA::SpawnHandler.new(robot: primary, ui_presenter: @ui, tracker: @tracker)
    spec = { name: "helper", model: nil, provider: nil, system_prompt: nil }

    result = handler.handle(AIA::HandlerContext.new(prompt: "help me", spawn_spec: spec))

    assert_equal "answer", result
  end

  def test_spawn_with_auto_detect
    specialist = mock('specialist')
    specialist.stubs(:run).returns(OpenStruct.new(reply: "Database insight"))

    primary = mock('primary')
    primary.stubs(model: 'gpt-4o-mini', provider: nil)
    primary.stubs(:name).returns("Alice")
    primary.stubs(:respond_to?).with(:bus).returns(true)
    primary.stubs(:bus).returns(mock('bus'))
    primary.stubs(:with_bus)
    primary.stubs(:chief).returns(primary)
    primary.stubs(:network?).returns(false)

    # First call: detect specialist type
    primary.stubs(:run)
           .returns(OpenStruct.new(reply: "database_expert\nYou are a database optimization specialist."))
           .then.returns(OpenStruct.new(reply: "Database insight"))

    primary.expects(:spawn).with(
      name: "database_expert",
      config: instance_of(RobotLab::RunConfig),
      system_prompt: "You are a database optimization specialist."
    ).returns(specialist)

    handler = AIA::SpawnHandler.new(
      robot: primary, ui_presenter: @ui, tracker: @tracker
    )

    result = handler.handle(AIA::HandlerContext.new(prompt: "How do I optimize this query?"))

    assert_equal "Database insight", result
  end

  def test_spawn_caches_specialists
    specialist = mock('specialist')
    specialist.stubs(:run).returns(OpenStruct.new(reply: "Answer"))

    primary = mock('primary')
    primary.stubs(model: 'gpt-4o-mini', provider: nil)
    primary.stubs(:name).returns("Alice")
    primary.stubs(:respond_to?).with(:bus).returns(true)
    primary.stubs(:bus).returns(mock('bus'))
    primary.stubs(:with_bus)
    primary.stubs(:chief).returns(primary)
    primary.stubs(:network?).returns(false)
    # spawn should only be called once
    primary.expects(:spawn).once.returns(specialist)

    handler = AIA::SpawnHandler.new(
      robot: primary, ui_presenter: @ui, tracker: @tracker
    )

    handler.handle(AIA::HandlerContext.new(prompt: "Q1", specialist_type: "expert"))
    handler.handle(AIA::HandlerContext.new(prompt: "Q2", specialist_type: "expert"))
  end

  def test_spawn_replaces_a_specialist_when_model_provider_or_instructions_change
    primary = build_primary
    handler = AIA::SpawnHandler.new(robot: primary, ui_presenter: @ui, tracker: @tracker)
    specs = [
      { model: 'gpt-4o', provider: 'openai', system_prompt: 'Review the design.' },
      { model: 'gpt-4o-mini', provider: 'openai', system_prompt: 'Review the design.' },
      { model: 'gpt-4o-mini', provider: 'openrouter', system_prompt: 'Review the design.' },
      { model: 'gpt-4o-mini', provider: 'openrouter', system_prompt: 'Review the tests.' }
    ]

    specs.each_with_index do |spec, index|
      prompt = "Question #{index}"
      reply = "Answer #{index}"
      specialist = mock("specialist #{index}")
      specialist.expects(:run).with(prompt, mcp: :inherit, tools: :inherit).returns(OpenStruct.new(reply: reply))
      primary.expects(:spawn).with(name: 'expert', model: spec[:model], provider: spec[:provider],
                                   system_prompt: spec[:system_prompt], config: instance_of(RobotLab::RunConfig)).returns(specialist)

      assert_equal reply, handler.handle(AIA::HandlerContext.new(prompt:, spawn_spec: spec.merge(name: 'expert')))
    end
  end

  def test_spawn_reuses_a_specialist_until_the_client_changes
    primary = build_primary
    new_primary = build_primary
    specialist = mock('old specialist')
    specialist.expects(:run).twice.returns(OpenStruct.new(reply: 'Old answer'))
    new_specialist = mock('new specialist')
    new_specialist.expects(:run).once.returns(OpenStruct.new(reply: 'Fresh answer'))
    primary.expects(:spawn).once.returns(specialist)
    new_primary.expects(:spawn).once.returns(new_specialist)
    handler = AIA::SpawnHandler.new(robot: primary, ui_presenter: @ui, tracker: @tracker)
    context = AIA::HandlerContext.new(prompt: 'Question', specialist_type: 'expert')

    assert_equal 'Old answer', handler.handle(context)
    handler.robot = primary
    assert_equal 'Old answer', handler.handle(context)
    handler.robot = new_primary
    assert_equal 'Fresh answer', handler.handle(context)
  end

  def test_spawn_uses_first_robot_from_network
    specialist = mock('specialist')
    specialist.stubs(:run).returns(OpenStruct.new(reply: "Answer"))

    primary = mock('primary')
    primary.stubs(model: 'gpt-4o-mini', provider: nil)
    primary.stubs(:name).returns("Alice")
    primary.stubs(:respond_to?).with(:bus).returns(true)
    primary.stubs(:bus).returns(mock('bus'))
    primary.stubs(:with_bus)
    primary.stubs(:spawn).returns(specialist)

    network = mock('network')
    network.stubs(:is_a?).with(RobotLab::Network).returns(true)
    network.stubs(:network?).returns(true)
    network.stubs(:chief).returns(primary)
    network.stubs(:robots).returns({ alice: primary })
    network.robots.stubs(:values).returns([primary])

    handler = AIA::SpawnHandler.new(
      robot: network, ui_presenter: @ui, tracker: @tracker
    )

    result = handler.handle(AIA::HandlerContext.new(prompt: "Question", specialist_type: "test_expert"))
    assert_equal "Answer", result
  end

  def test_spawn_tracks_in_trakflow_when_available
    specialist = mock('specialist')
    specialist.stubs(:run).returns(OpenStruct.new(reply: "Answer"))

    coordinator = mock('coordinator')
    coordinator.stubs(:available?).returns(true)
    coordinator.expects(:create_task).with(
      anything,
      assignee: "test_expert",
      labels: %w[specialist spawned],
      creator: "Alice"
    )
    AIA.stubs(:task_coordinator).returns(coordinator)

    primary = mock('primary')
    primary.stubs(model: 'gpt-4o-mini', provider: nil)
    primary.stubs(:name).returns("Alice")
    primary.stubs(:respond_to?).with(:bus).returns(true)
    primary.stubs(:bus).returns(mock('bus'))
    primary.stubs(:with_bus)
    primary.stubs(:chief).returns(primary)
    primary.stubs(:network?).returns(false)
    primary.stubs(:spawn).returns(specialist)

    handler = AIA::SpawnHandler.new(
      robot: primary, ui_presenter: @ui, tracker: @tracker
    )

    handler.handle(AIA::HandlerContext.new(prompt: "Question", specialist_type: "test_expert"))
  end

  # ---------------------------------------------------------------------------
  # 5.2 — Lifecycle: max cache size + cleanup!
  # ---------------------------------------------------------------------------

  def test_cleanup_clears_all_cached_specialists
    specialist = mock('specialist')
    specialist.stubs(:run).returns(OpenStruct.new(reply: "Answer"))

    primary = mock('primary')
    primary.stubs(model: 'gpt-4o-mini', provider: nil)
    primary.stubs(:name).returns("Alice")
    primary.stubs(:respond_to?).with(:bus).returns(true)
    primary.stubs(:bus).returns(mock('bus'))
    primary.stubs(:with_bus)
    primary.stubs(:chief).returns(primary)
    primary.stubs(:network?).returns(false)
    primary.stubs(:spawn).returns(specialist)

    handler = AIA::SpawnHandler.new(robot: primary, ui_presenter: @ui, tracker: @tracker)
    handler.handle(AIA::HandlerContext.new(prompt: "Q", specialist_type: "expert_a"))
    handler.handle(AIA::HandlerContext.new(prompt: "Q", specialist_type: "expert_b"))

    handler.cleanup!
    assert_equal 0, handler.instance_variable_get(:@spawned).size
  end

  def test_cache_evicts_oldest_when_max_size_exceeded
    specialists = AIA::SpawnHandler::MAX_CACHE_SIZE.times.map do |i|
      s = mock("specialist_#{i}")
      s.stubs(:run).returns(OpenStruct.new(reply: "Answer #{i}"))
      s
    end

    primary = mock('primary')
    primary.stubs(model: 'gpt-4o-mini', provider: nil)
    primary.stubs(:name).returns("Alice")
    primary.stubs(:respond_to?).with(:bus).returns(true)
    primary.stubs(:bus).returns(mock('bus'))
    primary.stubs(:with_bus)
    primary.stubs(:chief).returns(primary)
    primary.stubs(:network?).returns(false)
    primary.stubs(:spawn).with { true }.returns(*(specialists + [specialists[0]]))

    handler = AIA::SpawnHandler.new(robot: primary, ui_presenter: @ui, tracker: @tracker)

    # Fill the cache to MAX_CACHE_SIZE
    AIA::SpawnHandler::MAX_CACHE_SIZE.times do |i|
      handler.handle(AIA::HandlerContext.new(prompt: "Q#{i}", specialist_type: "role_#{i}"))
    end

    cache = handler.instance_variable_get(:@spawned)
    assert_equal AIA::SpawnHandler::MAX_CACHE_SIZE, cache.size

    # Spawning one more should evict the oldest ("role_0")
    handler.handle(AIA::HandlerContext.new(prompt: "New Q", specialist_type: "role_new"))

    cache = handler.instance_variable_get(:@spawned)
    assert_equal AIA::SpawnHandler::MAX_CACHE_SIZE, cache.size
    refute cache.key?("role_0"), "Oldest entry should have been evicted"
    assert cache.key?("role_new"), "New entry should be present"
  end

  def test_force_spawn_flag_and_type
    @turn_state.request(:spawn, type: "data_scientist")

    assert @turn_state.force_spawn
    assert_equal "data_scientist", @turn_state.spawn_type

    @turn_state.clear!
    refute @turn_state.force_spawn
    assert_nil @turn_state.spawn_type
  end

  private

  # A primary robot mock that is its own chief and already on a bus.
  def build_primary
    primary = mock('primary')
    primary.stubs(model: 'gpt-4o-mini', provider: nil)
    primary.stubs(:name).returns("Tobor")
    primary.stubs(:respond_to?).with(:bus).returns(true)
    primary.stubs(:bus).returns(mock('bus'))
    primary.stubs(:with_bus)
    primary.stubs(:chief).returns(primary)
    primary.stubs(:network?).returns(false)
    primary
  end
end
