# frozen_string_literal: true

# test/aia/context_usage_test.rb

require_relative '../test_helper'
require_relative '../../lib/aia'

class ContextUsageTest < Minitest::Test
  Msg = Struct.new(:content)

  def test_estimated_tokens_is_characters_over_four
    assert_equal 0, AIA::ContextUsage.estimated_tokens([])
    assert_equal 0, AIA::ContextUsage.estimated_tokens(nil)
    assert_equal 25, AIA::ContextUsage.estimated_tokens([Msg.new('a' * 60), Msg.new('b' * 40)])
    assert_equal 2, AIA::ContextUsage.estimated_tokens([Msg.new(nil), Msg.new('abcdefghi')])
  end

  def test_auto_compactor_uses_the_same_estimate
    messages = [Msg.new('x' * 4003)]

    assert_equal AIA::ContextUsage.estimated_tokens(messages), AIA::AutoCompactor.estimated_tokens(messages)
  end

  def test_window_prefers_the_robot_context_window_override
    config = AIA::Config.new
    config.robot.context_window = 8192

    assert_equal 8192, AIA::ContextUsage.window('gpt-4o-mini', config)
  end

  def test_window_falls_back_to_the_model_registry
    assert_equal RubyLLM.models.find('gpt-4o-mini').context_window,
                 AIA::ContextUsage.window('gpt-4o-mini', AIA::Config.new)
  end

  def test_window_is_unknown_for_an_unknown_model_or_none
    assert_nil AIA::ContextUsage.window('no-such-model-xyz')
    assert_nil AIA::ContextUsage.window(nil)
  end

  def test_describe_with_a_window
    assert_equal '~12,345 tokens (6% of a 200,000-token window)', AIA::ContextUsage.describe(12_345, 200_000)
  end

  def test_describe_without_a_window
    assert_equal '~40 tokens (context window unknown)', AIA::ContextUsage.describe(40, nil)
  end

  def test_a_string_window_is_converted_and_nonsense_is_unknown
    config = AIA::Config.new
    config.robot.context_window = '8192'

    assert_equal 8192, AIA::ContextUsage.window('no-such-model-xyz', config)
    assert_equal '~40 tokens (0% of a 8,192-token window)', AIA::ContextUsage.describe(40, '8192')
    assert_equal '~40 tokens (context window unknown)', AIA::ContextUsage.describe(40, 'lots')
    assert_equal '~40 tokens (context window unknown)', AIA::ContextUsage.describe(40, 0)
  end

  def test_shrinkage
    before = [Msg.new('a' * 4000), Msg.new('b' * 400)]
    after  = [Msg.new('a' * 400)]

    assert_equal '2 → 1 messages, ~1,100 → ~100 tokens', AIA::ContextUsage.shrinkage(before, after)
  end
end
