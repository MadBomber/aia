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

  def test_call_raises_on_an_empty_reply
    summarizer = AIA::CompactionSummarizer.build(@config)
    answering(summarizer.instance_variable_get(:@robot), '')

    assert_raises(AIA::Error) { summarizer.call('anything') }
  end
end
