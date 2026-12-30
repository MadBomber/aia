# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../../lib/aia'

class MentionRouterHyphenatedNamesTest < Minitest::Test
  def setup
    @config = OpenStruct.new(
      flags: OpenStruct.new(chat: true, debug: false, verbose: false, tokens: false),
      models: [OpenStruct.new(name: 'gpt-4o-mini')],
      mcp_servers: [],
      audio: OpenStruct.new(speak_command: nil),
      output: OpenStruct.new(file: nil, append: false)
    )
    AIA.stubs(:config).returns(@config)
    AIA.stubs(:speak?).returns(false)

    @ui = mock('ui_presenter')
    @ui.stubs(:display_info)
    @ui.stubs(:display_ai_response)
    @ui.stubs(:display_separator)

    @tracker = mock('session_tracker')
    @tracker.stubs(:record_turn)

    @streaming_runner = mock('streaming_runner')
    @handler = AIA::MentionRouter.new(
      ui_presenter: @ui,
      tracker: @tracker,
      streaming_runner: @streaming_runner
    )
  end

  # Regression for #280: recruits with hyphens in their names must be reachable via @mention.
  def test_hyphenated_robot_names_are_addressable
    tokens = '@code-reviewer please look'.scan(AIA::MentionRouter::MENTION).flatten
    assert_equal ['code-reviewer'], tokens

    reviewer = build_mock_robot('code-reviewer')
    network = mock_network([reviewer])
    captured_prompt = nil
    @streaming_runner.stubs(:run).with { |*args| captured_prompt = args[1]; true }
                     .returns([OpenStruct.new(reply: 'hi'), nil, 0.05])
    @handler.handle(AIA::HandlerContext.new(robot: network, prompt: '@code-reviewer, please help'))

    refute_includes captured_prompt, '@code-reviewer'
    assert_includes captured_prompt, 'please help'

    captured = nil
    @streaming_runner.stubs(:run).with { |*args| captured = args[1]; true }
                     .returns([OpenStruct.new(reply: 'ok'), nil, 0.0])
    @handler.handle(AIA::HandlerContext.new(robot: network, prompt: 'ask @code-reviewer to look'))

    assert_includes captured, '@code-reviewer'
    assert_includes captured, 'ask'
  end

  # /learn @code-reviewer ... teaches that robot, not the chief.
  def test_learn_targets_accept_hyphenated_names
    reviewer = build_mock_robot('code-reviewer')

    assert_equal 'code-reviewer', AIA::LearningTargets.mention('@code-reviewer', [reviewer])
    assert_nil AIA::LearningTargets.mention('@code', [reviewer])
    assert_equal '(no robot named @code-reviwer; taught as text)',
                 AIA::LearningTargets.stray_mention('@code-reviwer check the tests')
  end

  # /search @code-reviewer ... searches that robot's conversation.
  def test_search_target_accepts_hyphenated_names
    reviewer = build_mock_robot('code-reviewer')
    chief    = build_mock_robot('Tobor')
    robots   = { 'Tobor' => chief, 'code-reviewer' => reviewer }

    assert_equal [reviewer, %w[flaky tests]], AIA::ConversationSearch.target(%w[@code-reviewer flaky tests], robots, chief)
    assert_equal [chief, %w[@code flaky]], AIA::ConversationSearch.target(%w[@code flaky], robots, chief)
  end

  private

  def build_mock_robot(name)
    r = mock(name.downcase)
    r.stubs(:name).returns(name)
    r.stubs(:model).returns('gpt-4o-mini')
    r.stubs(:respond_to?).with(:chat).returns(false)
    r
  end

  def mock_network(robot_list)
    network = mock('network')
    network.stubs(:is_a?).with(RobotLab::Network).returns(true)
    network.stubs(:network?).returns(true)
    robot_hash = robot_list.to_h { |r| [r.name.downcase.to_sym, r] }
    network.stubs(:robots).returns(robot_hash)
    network.robots.stubs(:values).returns(robot_list)
    network.stubs(:crew).returns(robot_hash.values)
    network
  end
end
