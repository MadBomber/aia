# frozen_string_literal: true

# test/aia/learnings_wiring_test.rb
#
# Which robots get the saved learnings: every robot that takes part in the
# conversation (the chief, a multi-model roster, recruits), and none of the
# throwaway robots (probes, verifiers, the foreman, the /compact
# summarizer). /spawn specialists take part in the conversation and get them.
# Learnings survive a rebuild (/model, RobotSync). With learnings disabled
# and no /learn, what reaches the model is exactly what it was before.
#
# Real RobotLab robots are built (no LLM call is made); RobotLab.hooks is
# stubbed with a private registry and the store lives in a temp directory.

require_relative '../test_helper'
require 'tmpdir'
require_relative '../../lib/aia'
require_relative '../../lib/aia/verification_network'
require_relative '../../lib/aia/prompt_decomposer'
require_relative '../../lib/aia/layered_orchestrator'
require_relative '../../lib/aia/spawn_handler'
require_relative '../../lib/aia/tools/delegate_to_foreman_tool'

class LearningsWiringTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir('learnings_wiring')
    @config = AIA::Config.new
    @config.models = AIA::Config::TO_MODEL_SPECS.call(['gpt-4o-mini'])
    @config.flags.no_mcp = true
    @config.loaded_tools = []
    @config.paths.aia_dir = @dir
    AIA.stubs(:config).returns(@config)
    AIA.stubs(:mcp_manager).returns(nil)
    AIA::ToolLoader.stubs(:filtered_tools).returns([])
    AIA::ToolLoader.stubs(:cached_tools).returns([])
    RobotLab.stubs(:hooks).returns(RobotLab::HookRegistry.new)
    AIA::Learnings.reset!
    AIA::LearningRecorder.drain
  end

  def teardown
    AIA::Learnings.reset!
    AIA::LearningRecorder.drain
    AIA.client = nil
    FileUtils.rm_rf(@dir)
  end

  def enable_with(*texts)
    @config.learnings.enabled = true
    store_dir = File.join(@dir, 'learnings')
    FileUtils.mkdir_p(store_dir)
    File.write(File.join(store_dir, 'global.md'), texts.map { "- #{it}\n" }.join)
    AIA::Learnings.start(@config, writable: true, notify: ->(_line) {})
  end

  # The message the robot's LLM call receives, captured instead of sent.
  def sent_message(robot, prompt)
    sent = nil
    robot.define_singleton_method(:ask) do |message = nil, *, **|
      sent = message
      RubyLLM::Message.new(role: :assistant, content: 'ok', input_tokens: 1, output_tokens: 1, model: 'gpt-4o-mini')
    end
    robot.run(prompt, mcp: :none, tools: :none)
    sent
  end

  # --- robots in the conversation ------------------------------------------------

  def test_the_chief_gets_the_stored_learnings
    enable_with('one', 'two')

    assert_equal %w[one two], AIA::RobotFactory.build(@config).chief.learnings
  end

  def test_every_robot_of_a_multi_model_roster
    enable_with('one')
    @config.models = AIA::Config::TO_MODEL_SPECS.call(%w[gpt-4o-mini claude-haiku-4-5])

    AIA::RobotFactory.build(@config).crew.each { assert_equal ['one'], it.learnings, it.name }
  end

  def test_the_consensus_synthesizer_too
    enable_with('one')
    @config.models = AIA::Config::TO_MODEL_SPECS.call(%w[gpt-4o-mini claude-haiku-4-5])
    @config.flags.consensus = true

    crew = AIA::RobotFactory.build(@config).crew
    assert_equal 3, crew.size
    crew.each { assert_equal ['one'], it.learnings, it.name }
  end

  def test_a_recruit
    enable_with('one')
    AIA.client = AIA::RobotFactory.build(@config)

    assert_equal ['one'], AIA::Crew.recruit(name: 'helper').learnings
  end

  def test_the_learnings_block_reaches_the_model
    enable_with('Answer in metric units.')
    chief = AIA::RobotFactory.build(@config).chief

    assert_equal "LEARNINGS FROM PREVIOUS RUNS:\n- Answer in metric units.\n\nHow far?", sent_message(chief, 'How far?')
  end

  # --- throwaway robots ------------------------------------------------------------

  def test_throwaway_robots_get_none
    enable_with('one')
    orchestrator = AIA::LayeredOrchestrator.new(robot: nil, ui_presenter: nil, tracker: nil, build_dir: Dir.pwd)
    AIA::DelegateToForemanTool.reset!
    throwaway = [AIA::PromptDecomposer.new(nil).send(:build_probe_robot),
                 orchestrator.send(:build_probe, 'lead'),
                 AIA::DelegateToForemanTool.send(:build_foreman),
                 *AIA::VerificationNetwork.build(@config).robots.values]

    throwaway.each { assert_empty it.learnings, it.name }
  ensure
    AIA::DelegateToForemanTool.reset!
  end

  def test_a_spawned_specialist_gets_the_learnings
    enable_with('one')
    crew = AIA::RobotFactory.build(@config)
    chief = crew.chief
    spawned = nil
    chief.define_singleton_method(:spawn) { |**opts| spawned = super(**opts).tap { it.stubs(:run).returns('ok') } }
    handler = AIA::SpawnHandler.new(robot: crew, ui_presenter: stub_everything, tracker: stub_everything)

    handler.handle(AIA::HandlerContext.new(prompt: 'q', specialist_type: 'expert'))

    assert_equal ['one'], spawned.learnings
  end

  def test_a_rebuilt_crew_spawns_fresh_specialists
    enable_with('one')
    crew = AIA::RobotFactory.build(@config)
    spawned = []
    [crew, rebuilt = AIA::RobotFactory.build(@config)].each do |each_crew|
      each_crew.chief.define_singleton_method(:spawn) { |**opts| super(**opts).tap { spawned << it.tap { it.stubs(:run).returns('ok') } } }
    end
    handler = AIA::SpawnHandler.new(robot: crew, ui_presenter: stub_everything, tracker: stub_everything)
    context = AIA::HandlerContext.new(prompt: 'q', specialist_type: 'expert')

    handler.handle(context)
    handler.robot = crew
    handler.handle(context)
    handler.robot = rebuilt
    handler.handle(context)

    assert_equal 2, spawned.size
  end

  # --- rebuilds --------------------------------------------------------------------

  def test_a_rebuild_keeps_saved_and_session_only_learnings
    enable_with('saved one')
    AIA.client = AIA::RobotFactory.build(@config)
    AIA::LearningReplay.teach([AIA.client.chief], ['session only']) # taught quietly: held, not saved
    store_before = File.read(AIA::Learnings.store.path)

    rebuilt = AIA::RobotFactory.rebuild(@config, history_mode: :clean)

    assert_equal ['saved one', 'session only'], rebuilt.chief.learnings
    assert_equal store_before, File.read(AIA::Learnings.store.path)
  end

  def test_a_rebuild_through_robot_sync_keeps_learnings
    AIA.client = AIA::RobotFactory.build(@config)
    AIA.client.chief.learn('session only')
    sync = AIA::RobotSync.new(@config, AIA.client, notify: ->(_line) {})
    @config.models = AIA::Config::TO_MODEL_SPECS.call(['gpt-4o'])
    @config.model_switch_history = 'clean'

    rebuilt = sync.call(AIA.client)

    assert_equal 'gpt-4o', rebuilt.chief.model
    assert_equal ['session only'], rebuilt.chief.learnings
  end

  def test_rebuild_leaves_out_forgotten_learnings
    AIA.client = AIA::RobotFactory.build(@config)
    AIA.client.chief.learn('keep')
    AIA.client.chief.learn('drop')

    assert_equal ['keep'], AIA::RobotFactory.rebuild(@config, forget: ['drop']).chief.learnings
  end

  # --- learnings disabled ----------------------------------------------------------

  def test_disabled_without_learn_changes_nothing
    AIA::Learnings.start(@config, writable: true, notify: ->(line) { flunk "unexpected note: #{line}" })
    chief = AIA::RobotFactory.build(@config).chief

    assert_empty chief.learnings
    assert_equal 'How far?', sent_message(chief, 'How far?')
    assert_empty Dir.children(@dir), 'nothing is written under the aia directory'
  end
end
