# frozen_string_literal: true

# test/aia/durable_memory_test.rb
#
# memory.durable: robot_lab-durable's hook and tools on the robots that take
# part in the conversation. robot_lab-durable needs htm and PostgreSQL and
# is not in this bundle, so these tests use a fake with the gem's public
# shape (a Hook subclass and two Tool classes; see DurableFixtures). Real
# RobotLab robots are built; no LLM call and no database is used.

require_relative '../test_helper'
require_relative '../../lib/aia'
require_relative '../../lib/aia/verification_network'

module DurableFixtures
  class Hook < RobotLab::Hook
    self.namespace = :durable_fake
  end

  class RecallKnowledge < RobotLab::Tool
    description 'Recall past knowledge'
    parameter :query, type: 'string', description: 'what to recall'
    def execute(query:) = "nothing about #{query}"
  end

  class RecordKnowledge < RobotLab::Tool
    description 'Record knowledge'
    parameter :content, type: 'string', description: 'what to record'
    def execute(content:) = "Recorded: #{content}"
  end

  API = AIA::DurableMemory::Api.new(hook: Hook, recall_tool: RecallKnowledge, record_tool: RecordKnowledge)
end

class DurableMemoryTest < Minitest::Test
  def setup
    @config = AIA::Config.new
    @config.models = AIA::Config::TO_MODEL_SPECS.call(['gpt-4o-mini'])
    @config.flags.no_mcp = true
    @config.loaded_tools = []
    @lines = []
    AIA.stubs(:config).returns(@config)
    AIA.stubs(:mcp_manager).returns(nil)
    AIA::ToolLoader.stubs(:filtered_tools).returns([])
    AIA::ToolLoader.stubs(:cached_tools).returns([])
    RobotLab.stubs(:hooks).returns(RobotLab::HookRegistry.new)
    AIA::Extensions.reset!
    AIA::Extensions.notifier = ->(line) { @lines << line }
    AIA::DurableMemory.reset!
    AIA::DurableMemory.stubs(:check_backend!)
  end

  def teardown
    AIA::DurableMemory.reset!
    AIA::Extensions.reset!
    AIA.client = nil
  end

  def turn_on!
    @config.memory.durable = true
    AIA::Extensions.detector = ->(ext) { ext == :durable }
    AIA::DurableMemory.api_reader = -> { DurableFixtures::API }
    assert AIA::DurableMemory.start(@config)
  end

  def discover_durable_tools!
    @config.loaded_tools = DurableFixtures::API.tool_classes
    AIA::ToolLoader.stubs(:cached_tools).returns(@config.loaded_tools)
    AIA::ToolLoader.unstub(:filtered_tools)
  end

  def tool_classes(robot) = robot.local_tools.map(&:class)

  def test_off_by_default_changes_nothing
    AIA::Extensions.loader = ->(_path) { flunk 'nothing should be required' }

    refute AIA::DurableMemory.start(@config)
    chief = AIA::RobotFactory.build(@config).chief

    assert_empty chief.local_tools
    assert_empty chief.hooks.registrations
    assert_empty AIA::DurableMemory.tools
    assert_equal [1], AIA::DurableMemory.fresh([1])
    assert_empty @lines
  end

  def test_set_with_the_gem_missing_is_one_line
    @config.memory.durable = true
    AIA::Extensions.detector = ->(_ext) { false }
    AIA::Extensions.loader   = ->(_path) { raise LoadError, 'cannot load such file -- htm' }

    refute AIA::DurableMemory.start(@config)
    refute AIA::DurableMemory.active?
    assert_equal 1, @lines.size
    assert_match(/\Amemory.durable needs the robot_lab-durable gem, which could not be loaded \(cannot load such file -- htm\): /,
                 @lines.first)
    assert @lines.first.end_with?('Continuing without durable memory.')
    assert_empty AIA::RobotFactory.build(@config).chief.local_tools
  end

  def test_unreachable_database_leaves_durable_memory_off
    @config.memory.durable = true
    AIA::Extensions.detector = ->(ext) { ext == :durable }
    AIA::DurableMemory.api_reader = -> { DurableFixtures::API }
    AIA::DurableMemory.expects(:check_backend!).raises(IOError, "connection refused\ncheck the server address")

    refute AIA::DurableMemory.start(@config)
    refute AIA::DurableMemory.active?
    assert_empty AIA::DurableMemory.tools
    assert_empty AIA::Extensions.active
    assert_empty AIA::ToolLoader.discover_tools & DurableFixtures::API.tool_classes
    assert_equal ['memory.durable could not start (connection refused). Continuing without durable memory.'], @lines
  end

  def test_runtime_error_while_loading_the_gem_leaves_durable_memory_off
    @config.memory.durable = true
    AIA::Extensions.detector = ->(_ext) { false }
    AIA::Extensions.loader = ->(_path) { raise RuntimeError, 'HTM initialization failed' }
    AIA::DurableMemory.expects(:check_backend!).never

    refute AIA::DurableMemory.start(@config)
    refute AIA::DurableMemory.active?
    assert_empty AIA::Extensions.active
    assert_equal ['memory.durable could not start (HTM initialization failed). Continuing without durable memory.'], @lines
  end

  def test_the_chief_gets_the_tools_and_the_hook
    turn_on!

    chief = AIA::RobotFactory.build(@config).chief

    assert_equal [DurableFixtures::RecallKnowledge, DurableFixtures::RecordKnowledge], tool_classes(chief)
    assert_equal [DurableFixtures::Hook], chief.hooks.registrations.map(&:handler_class)
    assert(chief.local_tools.all? { it.robot.equal?(chief) })
    assert_equal [:durable], AIA::Extensions.active
  end

  def test_discovered_tool_classes_are_not_added_a_second_time
    turn_on!
    discover_durable_tools!

    chief = AIA::RobotFactory.build(@config).chief

    assert_equal [DurableFixtures::RecallKnowledge, DurableFixtures::RecordKnowledge], tool_classes(chief)
    assert(chief.local_tools.all? { it.robot.equal?(chief) })
  end

  def test_throwaway_robots_do_not_get_discovered_tool_classes
    turn_on!
    discover_durable_tools!

    verifiers = AIA::VerificationNetwork.build(@config).robots.values

    assert_empty verifiers.flat_map(&:local_tools)
  end

  def test_every_robot_of_a_roster_gets_its_own_tools
    turn_on!
    @config.models = AIA::Config::TO_MODEL_SPECS.call(%w[gpt-4o-mini claude-haiku-4-5])

    crew = AIA::RobotFactory.build(@config).crew

    crew.each { assert_equal [DurableFixtures::Hook], it.hooks.registrations.map(&:handler_class), it.name }
    assert_equal 4, crew.flat_map(&:local_tools).uniq.size
  end

  def test_the_consensus_synthesizer_gets_neither
    turn_on!
    @config.models = AIA::Config::TO_MODEL_SPECS.call(%w[gpt-4o-mini claude-haiku-4-5])
    @config.flags.consensus = true

    weaver = AIA::RobotFactory.build(@config).crew.find { it.name == 'Weaver' }

    assert_empty weaver.local_tools
    assert_empty weaver.hooks.registrations
  end

  def test_a_recruit_gets_fresh_tools_bound_to_itself
    turn_on!
    AIA.client = AIA::RobotFactory.build(@config)
    chief = AIA.client.chief

    recruit = AIA::Crew.recruit(name: 'helper')

    assert_equal [DurableFixtures::RecallKnowledge, DurableFixtures::RecordKnowledge], tool_classes(recruit)
    assert(recruit.local_tools.all? { it.robot.equal?(recruit) })
    refute_includes recruit.local_tools, chief.local_tools.first
    assert_equal 1, recruit.hooks.registrations.size
  end

  def test_a_resumed_crewmate_gets_them_like_a_fresh_recruit
    turn_on!
    AIA.client = AIA::RobotFactory.build(@config)
    saved = { 'model' => 'gpt-4o-mini', 'recruit' => true, 'messages' => [] }

    AIA::SessionRestorer.restore(AIA.client, { 'robots' => { 'Ada' => saved } })
    ada = AIA.client.crew.find { it.name == 'Ada' }

    assert_equal [DurableFixtures::RecallKnowledge, DurableFixtures::RecordKnowledge], tool_classes(ada)
    assert(ada.local_tools.all? { it.robot.equal?(ada) })
    assert_equal 1, ada.hooks.registrations.size
  end

  def test_forget_rebuilds_the_chief_and_recruits_with_them
    turn_on!
    AIA.client = AIA::RobotFactory.build(@config)
    AIA::Crew.recruit(name: 'helper')

    fresh = AIA::LearningRefresh.new.call(@config, AIA.client, forget: []).client

    fresh.crew.each do |robot|
      assert_equal [DurableFixtures::RecallKnowledge, DurableFixtures::RecordKnowledge], tool_classes(robot), robot.name
      assert(robot.local_tools.all? { it.robot.equal?(robot) })
      assert_equal 1, robot.hooks.registrations.size
    end
    assert_includes fresh.crew.map(&:name), 'helper'
  end

  def test_a_rebuild_keeps_them_and_attaching_twice_registers_once
    turn_on!
    AIA.client = AIA::RobotFactory.build(@config)

    chief = AIA::RobotFactory.rebuild(@config).chief
    AIA::DurableMemory.attach(chief)

    assert_equal 1, chief.hooks.registrations.size
    assert_equal 2, chief.local_tools.size
  end

  def test_throwaway_robots_get_none
    turn_on!

    AIA::VerificationNetwork.build(@config).robots.each_value do |robot|
      assert_empty robot.hooks.registrations, robot.name
      refute(robot.local_tools.any?(DurableFixtures::RecordKnowledge), robot.name)
    end
  end

  def test_it_runs_alongside_the_learnings_store
    turn_on!

    assert_equal AIA::LearningSettings.method(:store_for), AIA::Learnings.store_builder
  end

  def test_the_gem_api_names_the_gems_classes
    error = assert_raises(NameError) { AIA::DurableMemory.gem_api }
    assert_match(/Durable/, error.message)
  end
end
