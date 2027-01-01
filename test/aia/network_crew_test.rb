# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../../lib/aia'
require_relative '../../lib/aia/debate_handler'
require_relative '../../lib/aia/mention_router'
require_relative '../../lib/aia/verification_network'

class NetworkCrewTest < Minitest::Test
  def setup
    @config = AIA::Config.new
    @config.models = AIA::Config::TO_MODEL_SPECS.call(%w[openai/gpt-5-mini openai/gpt-5-nano])
    @config.flags.consensus = true
    @config.flags.no_mcp = true
    @config.output.file = nil
    AIA.stubs(:config).returns(@config)
    AIA.stubs(:speak?).returns(false)
    AIA::ToolLoader.stubs(:filtered_tools).returns([])
    RobotLab.stubs(:hooks).returns(RobotLab::HookRegistry.new)
    RubyLLM::Provider.any_instance.stubs(:ensure_configured!)
    @ui = stub_everything('ui')
    @tracker = stub_everything('tracker')
  end

  def test_debate_and_broadcast_run_only_the_two_models
    network = AIA::RobotFactory.build(@config)
    members = @config.models.map { network.robot(it.internal_id) }
    assert_equal members, network.crew
    assert_equal members, AIA::HistoryTransfer.recipients(network)
    assert_equal 2, network.robot_count
    network.robot(:consensus).expects(:run).never
    members.each { it.expects(:run).twice.returns(OpenStruct.new(reply: 'CONVERGED')) }

    debate = AIA::DebateHandler.new(robot: network, ui_presenter: @ui, tracker: @tracker)
    debate.handle(AIA::HandlerContext.new(prompt: 'Compare the options'))
    members.each do |member|
      member.expects(:run).with('choose', mcp: :inherit, tools: :inherit).returns(OpenStruct.new(reply: 'OK'))
    end
    router = AIA::MentionRouter.new(ui_presenter: @ui, tracker: @tracker, streaming_runner: nil)
    assert router.handle(AIA::HandlerContext.new(robot: network, prompt: '@crew choose'))
    @ui.expects(:display_info).with(regexp_matches(/Unknown robot: @Weaver/))
    assert router.handle(AIA::HandlerContext.new(robot: network, prompt: '@Weaver choose'))
  end

  def test_a_recruit_can_share_the_synthesizers_name
    network = AIA::RobotFactory.build(@config)
    refute AIA::Crew.find_member(network, 'Weaver')

    recruit = AIA::Crew.recruit({ name: 'Weaver' }, network)
    assert_same recruit, AIA::Crew.find_member(network, 'weaver')
    refute_same recruit, network.robot(:consensus)
    network.remove_robot(recruit.name)
    assert_equal 2, network.crew.size
  end

  def test_retuning_still_reaches_the_synthesizer
    network = AIA::RobotFactory.build(@config)
    sync = AIA::RobotSync.new(@config, network)
    network.robots.each_value { it.expects(:update).once }

    @config.llm.max_tokens = 123
    assert_same network, sync.call(network)
  end

  def test_concurrent_mcp_workers_are_participants
    network = AIA::RobotFactory.build_concurrent_mcp_network(@config, [[], []])
    assert_equal [network.robot(:mcp_worker_0), network.robot(:mcp_worker_1)], network.crew
    assert_equal 'Weaver', network.robot(:synthesize).name
  end

  def test_verification_with_and_without_a_gate
    [nil, AIA::VerificationNetwork.gate].each do |gate|
      network = AIA::VerificationNetwork.build(@config, gate: gate)
      assert_equal [network.robot(:verify_a), network.robot(:verify_b)], network.crew
      assert_equal 'reconciler', network.robot(:reconcile).name
      assert_same gate, network.robot(:gate) if gate
    end
  end
end
