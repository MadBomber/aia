# frozen_string_literal: true

# test/aia/robot_sync_test.rb

require_relative '../test_helper'
require_relative '../../lib/aia'
require 'ostruct'

class RobotSyncTest < Minitest::Test
  # A factory whose llm_params mirror config.llm and whose rebuild returns a new client.
  class FakeFactory
    attr_reader :rebuilds

    def initialize
      @rebuilds = []
    end

    def llm_params(config, _model_spec = nil)
      config.llm.to_h.compact
    end

    def rebuild(config, history_mode:)
      @rebuilds << history_mode
      Object.new
    end
  end

  def setup
    @config = OpenStruct.new(
      models: AIA::Config::TO_MODEL_SPECS.call(['gpt-4o-mini']),
      llm: OpenStruct.new(temperature: 0.7),
      model_switch_history: 'clean'
    )
    @robot   = stub('robot', model: 'gpt-4o-mini', provider: nil)
    @factory = FakeFactory.new
    @sync    = AIA::RobotSync.new(@config, @robot, factory: @factory)
    AIA.stubs(:client=)
  end

  def test_unchanged_config_keeps_client
    assert_same @robot, @sync.call(@robot)
    assert_empty @factory.rebuilds
  end

  def test_llm_change_retunes_in_place
    @config.llm.temperature = 0.2
    @robot.expects(:update).with(temperature: 0.2, provider_options: {})
    assert_same @robot, @sync.call(@robot)
    assert_empty @factory.rebuilds
  end

  def test_retune_happens_once
    @config.llm.temperature = 0.2
    @robot.expects(:update).once
    @sync.call(@robot)
    @sync.call(@robot)
  end

  def test_retune_respects_temperature_support_in_either_model_order
    fixed = RobotLab.build(name: 'fixed', model: 'fixed', provider: 'claude_code')
    tunable = RobotLab.build(name: 'tunable', model: 'tunable', provider: 'claude_code')
    RubyLLM.models.stubs(:find).with('fixed').returns(OpenStruct.new(metadata: { temperature: false }))
    RubyLLM.models.stubs(:find).with('tunable').returns(OpenStruct.new(metadata: {}))

    [tunable, fixed].permutation do |robots|
      @config.models = AIA::Config::TO_MODEL_SPECS.call(robots.map(&:model))
      @config.llm.temperature = 0.7
      tunable.update(temperature: 0.7)
      crew = OpenStruct.new(crew: robots)
      sync = AIA::RobotSync.new(@config, crew)

      @config.llm.temperature = 0.2
      sync.call(crew)

      assert_equal 0.2, tunable.chat.temperature
      assert_nil fixed.chat.temperature
    end
  end

  def test_retune_drops_the_cloud_default_on_a_recruited_local_robot
    @config.llm.max_tokens = 1000
    crew = OpenStruct.new(crew: [@robot])
    sync = AIA::RobotSync.new(@config, crew)
    local = RobotLab.build(name: 'local', model: 'sonnet', provider: 'claude_code')
    local.update(max_output_tokens: 1000)
    crew.crew << local

    limit = AIA::RobotFactory::DEFAULT_LOCAL_MAX_TOKENS
    @robot.expects(:update).with(temperature: 0.7, max_output_tokens: limit, provider_options: {})
    @config.llm.max_tokens = limit
    sync.call(crew)

    assert_nil local.chat.max_output_tokens
  end

  def test_retune_clears_temperature_and_max_tokens_on_every_crew_member
    @config.llm.max_tokens = 1000
    crew = OpenStruct.new(crew: [@robot, stub('second robot', model: 'other', provider: nil)])
    sync = AIA::RobotSync.new(@config, crew, factory: @factory)
    crew.crew.each do |robot|
      chat = mock('chat')
      robot.stubs(:chat).returns(chat)
      robot.expects(:update).with(provider_options: {}).once
      chat.expects(:with_temperature).with(nil).once
      chat.expects(:with_max_output_tokens).with(nil).once
    end

    @config.llm.temperature = nil
    @config.llm.max_tokens = nil

    assert_same crew, sync.call(crew)
    assert_same crew, sync.call(crew)
    assert_empty @factory.rebuilds
  end

  def test_model_change_rebuilds_with_history_mode
    @config.models = AIA::Config::TO_MODEL_SPECS.call(['claude-haiku-4-5'])
    new_client = @sync.call(@robot)
    refute_same @robot, new_client
    assert_equal [:clean], @factory.rebuilds
    assert_same new_client, @sync.call(new_client)
  end

  def test_client_replaced_elsewhere_becomes_baseline
    other = mock('other')
    @config.models = AIA::Config::TO_MODEL_SPECS.call(['claude-haiku-4-5'])
    assert_same other, @sync.call(other)
    assert_empty @factory.rebuilds
  end

  def test_update_options_maps_params
    options = AIA::RobotSync.update_options(temperature: 0.3, max_tokens: 100, top_p: 0.9, presence_penalty: 0.1)
    assert_equal({ temperature: 0.3, max_output_tokens: 100, provider_options: { top_p: 0.9, presence_penalty: 0.1 } }, options)
    assert_equal({ provider_options: {} }, AIA::RobotSync.update_options({}))
  end

  def test_retune_updates_every_crew_member
    first  = stub('first', model: 'first', provider: nil)
    second = stub('second', model: 'second', provider: nil)
    crew   = OpenStruct.new(crew: [first, second])
    sync   = AIA::RobotSync.new(@config, crew, factory: @factory)
    @config.llm.temperature = 0.1
    first.expects(:update).with(temperature: 0.1, provider_options: {})
    second.expects(:update).with(temperature: 0.1, provider_options: {})
    sync.call(crew)
  end

  # --- robot: guards ---------------------------------------------------------

  # A chief with (or without) a conversation, as HistoryTransfer reads it.
  def chief_with(messages)
    chief = OpenStruct.new(messages: messages)
    OpenStruct.new(chief: chief, crew: [chief])
  end

  def turn(role, content) = OpenStruct.new(role: role, content: content)

  def test_guard_change_rebuilds_a_fresh_client_cleanly
    client = chief_with([turn(:system, 'You are Tobor.')])
    sync   = guard_sync(client)
    @config.robot = { max_tool_rounds: 5 }

    refute_same client, sync.call(client)
    assert_equal [:clean], @factory.rebuilds
  end

  # A RobotSync whose notes are collected in @notes.
  def guard_sync(client)
    @notes = []
    AIA::RobotSync.new(@config, client, factory: @factory, notify: ->(line) { @notes << line })
  end

  def test_guard_change_keeps_a_client_that_has_a_conversation
    client = chief_with([turn(:user, 'hi'), turn(:assistant, 'hello')])
    sync   = guard_sync(client)
    @config.robot = { token_budget: 1000 }

    assert_same client, sync.call(client)
    assert_same client, sync.call(client)
    assert_empty @factory.rebuilds
  end

  def test_guard_change_on_a_running_client_says_when_it_applies_once
    client = chief_with([turn(:user, 'hi'), turn(:assistant, 'hello')])
    sync   = guard_sync(client)
    @config.robot = { token_budget: 1000, cost_budget: 0.5 }

    sync.call(client)
    sync.call(client)

    assert_equal 1, @notes.size
    assert_match(/\ANote: robot\.token_budget, robot\.cost_budget apply to robots built from now on/, @notes.first)
  end

  def test_removing_a_guard_is_noted_too
    @config.robot = { token_budget: 1000 }
    client = chief_with([turn(:user, 'hi')])
    sync   = guard_sync(client)
    @config.robot = { token_budget: 'none' }

    sync.call(client)

    assert_match(/robot\.token_budget applies/, @notes.first)
  end

  def test_an_invalid_guard_change_is_a_configuration_error
    client = chief_with([turn(:user, 'hi')])
    sync   = guard_sync(client)
    @config.robot = { max_tool_rounds: -3 }

    error = assert_raises(AIA::ConfigurationError) { sync.call(client) }

    assert_equal 'robot.max_tool_rounds must be a positive whole number, got -3', error.message
    assert_empty @notes
  end

  def test_an_invalid_guard_change_is_caught_before_a_fresh_rebuild
    client = chief_with([])
    sync   = guard_sync(client)
    @config.robot = { cost_budget: 0 }

    assert_raises(AIA::ConfigurationError) { sync.call(client) }
    assert_empty @factory.rebuilds
  end

  def test_changed_guard_keys
    client = chief_with([])
    sync   = guard_sync(client)
    @config.robot = { max_tool_rounds: 4 }

    assert_equal [:max_tool_rounds], sync.changed_guard_keys
  end

  # stderr, so a one-shot `aia p1 p2 > out.txt` keeps the note out of out.txt.
  def test_default_notify_prints_to_stderr
    client = chief_with([turn(:user, 'hi')])
    sync   = AIA::RobotSync.new(@config, client, factory: @factory)
    @config.robot = { token_budget: 1000 }

    out, err = capture_io { sync.call(client) }

    assert_empty out
    assert_match(/robot\.token_budget applies/, err)
  end

  def test_guard_change_keeps_a_client_with_recruits
    client = chief_with([])
    sync   = guard_sync(client)
    client.crew << OpenStruct.new(messages: [])
    @config.robot = { cost_budget: 1.0 }

    assert_same client, sync.call(client)
    assert_empty @factory.rebuilds
  end

  def test_guards_changed_and_fresh
    client = chief_with([])
    sync   = guard_sync(client)

    refute sync.guards_changed?
    assert sync.fresh?(client)
    @config.robot = { doom_loop_threshold: 5 }
    assert sync.guards_changed?
  end
end
