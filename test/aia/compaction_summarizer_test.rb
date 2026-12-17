# frozen_string_literal: true

# test/aia/compaction_summarizer_test.rb
#
# The summarizer robot behind /compact. Its LLM call (#ask) is replaced, so
# no request is made.

require_relative '../test_helper'
require_relative '../../lib/aia'

class CompactionSummarizerTest < Minitest::Test
  def setup
    @config = AIA::Config.new
    @config.models = AIA::Config::TO_MODEL_SPECS.call(['gpt-4o-mini'])
    @config.flags.no_mcp = true
    # A private hook registry, so GuardMonitor is not left on the global one.
    @hooks = RobotLab::HookRegistry.new
    RobotLab.stubs(:hooks).returns(@hooks)
    AIA::GuardMonitor.install!
    AIA::GuardMonitor.drain
  end

  def teardown
    AIA::GuardMonitor.drain
    super
  end

  # A real robot whose LLM call answers +reply+, records each request with
  # the number of messages already in its chat, and keeps both, as ask does.
  def answering(robot, reply)
    asked = []
    robot.define_singleton_method(:ask) do |message, *, **|
      asked << [message, messages.size]
      chat.add_message(role: :user, content: message)
      chat.add_message(RubyLLM::Message.new(role: :assistant, content: reply, input_tokens: 10, output_tokens: 5))
    end
    asked
  end

  def test_build_makes_a_robot_on_the_primary_model_with_the_guards
    @config.robot.token_budget = 5_000

    summarizer = AIA::CompactionSummarizer.build(@config)
    robot      = summarizer.instance_variable_get(:@robot)

    assert_equal 'aia-summarizer', robot.name
    assert_equal 'gpt-4o-mini', robot.model
    assert_equal 5_000, robot.effective_config[:token_budget]
  end

  def test_build_returns_nil_without_a_model
    @config.models = []

    assert_nil AIA::CompactionSummarizer.build(@config)
    assert_nil AIA::CompactionSummarizer.build(nil)
  end

  def test_build_returns_nil_when_the_robot_cannot_be_built
    AIA::RobotFactory.stubs(:build_robot).raises(ArgumentError, 'bad provider')

    assert_nil AIA::CompactionSummarizer.build(@config)
  end

  def test_call_returns_the_reply_and_starts_each_request_from_a_blank_slate
    summarizer = AIA::CompactionSummarizer.build(@config)
    asked = answering(summarizer.instance_variable_get(:@robot), "  the gist \n")

    assert_equal 'the gist', summarizer.call('first')
    assert_equal 'the gist', summarizer.call('second')
    assert_equal [['first', 0], ['second', 0]], asked
  end

  # The call that crosses the token budget completed and was paid for: its
  # reply is used, #overrun says what happened, and the GuardMonitor notice
  # (with crew advice) is withdrawn. The next request is refused: Stopped
  # names the limit and the setting.
  def test_an_overrun_keeps_the_reply_and_the_next_request_is_stopped
    @config.robot.token_budget = 10
    summarizer = AIA::CompactionSummarizer.build(@config)
    answering(summarizer.instance_variable_get(:@robot), 'the gist')
    stops = AIA::GuardMonitor.stops

    assert_equal 'the gist', summarizer.call('first')
    assert_equal 'Token budget reached: 15 tokens used of 10', summarizer.overrun
    assert_empty AIA::GuardMonitor.drain
    assert_operator AIA::GuardMonitor.stops, :>, stops

    error = assert_raises(AIA::CompactionSummarizer::Stopped) { summarizer.call('second') }

    assert_equal 'Token budget reached: 15 tokens used of 10', error.message
    assert_equal 'robot.token_budget', error.setting
    assert_empty AIA::GuardMonitor.drain
  end

  # TurnRecorder counts each request for /cost, labelled 'compaction'; it
  # is not a chat turn.
  def test_completed_requests_are_recorded_for_cost_but_are_not_turns
    tracker = AIA::SessionTracker.new
    AIA::TurnRecorder.install!
    AIA::TurnRecorder.tracker = tracker
    summarizer = AIA::CompactionSummarizer.build(@config)
    answering(summarizer.instance_variable_get(:@robot), 'the gist')

    summarizer.call('first')

    assert_equal 0, tracker.turn_count
    assert_equal 1, tracker.turns.size
    assert_equal 'gpt-4o-mini', tracker.turns.first[:model]
    assert_equal 15, tracker.turns.first[:tokens]
    assert_equal 'compaction', tracker.turns.first[:purpose]
    assert_nil AIA::RunPurpose.current
  ensure
    AIA::TurnRecorder.tracker = nil
  end

  def test_overrun_is_nil_until_a_budget_is_crossed
    summarizer = AIA::CompactionSummarizer.build(@config)
    answering(summarizer.instance_variable_get(:@robot), 'the gist')

    summarizer.call('first')

    assert_nil summarizer.overrun
  end

  def test_other_errors_pass_through
    summarizer = AIA::CompactionSummarizer.build(@config)
    summarizer.instance_variable_get(:@robot).define_singleton_method(:ask) { |*, **| raise RobotLab::InferenceError, 'API 500' }

    assert_raises(RobotLab::InferenceError) { summarizer.call('anything') }
  end

  def test_call_raises_on_an_empty_reply
    summarizer = AIA::CompactionSummarizer.build(@config)
    answering(summarizer.instance_variable_get(:@robot), '')

    assert_raises(AIA::CompactionSummarizer::EmptyReply) { summarizer.call('anything') }
  end
end
