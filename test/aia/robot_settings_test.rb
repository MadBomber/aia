# frozen_string_literal: true

# test/aia/robot_settings_test.rb

require_relative '../test_helper'
require_relative '../../lib/aia'
require 'ostruct'

class RobotSettingsTest < Minitest::Test
  DEFAULTS = {
    auto_compact: 'none', compact_threshold: 0.80, context_window: nil, max_tool_rounds: nil,
    doom_loop_threshold: nil, token_budget: nil, cost_budget: nil
  }.freeze

  def config(**robot)
    OpenStruct.new(robot: MywayConfig::ConfigSection.new(DEFAULTS.merge(robot)))
  end

  def params(**robot)
    AIA::RobotSettings.run_config_params(config(**robot))
  end

  # --- values ---------------------------------------------------------------

  def test_values_drops_unset_keys
    assert_equal({ compact_threshold: 0.80 }, AIA::RobotSettings.values(config))
  end

  def test_values_treats_unset_words_as_unset
    cfg = config(auto_compact: false, token_budget: 'none', cost_budget: 'off', max_tool_rounds: '~', context_window: 8192)

    assert_equal({ compact_threshold: 0.80, context_window: 8192 }, AIA::RobotSettings.values(cfg))
  end

  def test_unset_word
    ['none', 'off', 'no', 'false', 'nil', 'null', '~', 'NONE', '', '  ', :none].each { assert AIA::RobotSettings.unset_word?(it), it.inspect }
    assert AIA::RobotSettings.unset_word?(false)
    refute AIA::RobotSettings.unset_word?(0)
    refute AIA::RobotSettings.unset_word?('0')
    refute AIA::RobotSettings.unset_word?('context_window')
    refute AIA::RobotSettings.unset_word?(nil)
  end

  def test_values_is_empty_without_a_robot_section
    assert_empty AIA::RobotSettings.values(OpenStruct.new)
    assert_empty AIA::RobotSettings.values(Object.new)
  end

  def test_values_ignores_unknown_keys
    cfg = OpenStruct.new(robot: { max_tool_rounds: 4, bogus: 1 })

    assert_equal({ max_tool_rounds: 4 }, AIA::RobotSettings.values(cfg))
  end

  # --- run_config_params ----------------------------------------------------

  def test_defaults_contribute_nothing
    assert_empty params
  end

  def test_each_passthrough_key_appears_only_when_set
    assert_equal({ max_tool_rounds: 5 }, params(max_tool_rounds: 5))
    assert_equal({ doom_loop_threshold: 4 }, params(doom_loop_threshold: 4))
    assert_equal({ token_budget: 10_000 }, params(token_budget: 10_000))
    assert_equal({ cost_budget: 0.5 }, params(cost_budget: 0.5))
  end

  def test_auto_compact_none_or_blank_adds_no_key
    assert_empty params(auto_compact: 'none')
    assert_empty params(auto_compact: :none)
    assert_empty params(auto_compact: nil)
    assert_empty params(auto_compact: ' ')
  end

  def test_context_window_without_auto_compact_adds_no_key
    assert_empty params(context_window: 8192)
  end

  def test_auto_compact_context_window_uses_core_strategy
    assert_equal({ auto_compact: :context_window, compact_threshold: 0.80 }, params(auto_compact: 'context_window'))
    assert_equal({ auto_compact: :context_window, compact_threshold: 0.6 },
                 params(auto_compact: 'Context_Window', compact_threshold: 0.6))
  end

  def test_threshold_defaults_when_missing
    cfg = OpenStruct.new(robot: { auto_compact: 'context_window' })

    assert_equal 0.80, AIA::RobotSettings.run_config_params(cfg)[:compact_threshold]
  end

  def test_context_window_override_passes_a_proc
    result = params(auto_compact: 'context_window', context_window: 8192)

    assert_kind_of Proc, result[:auto_compact]
    assert_equal 1, result[:auto_compact].arity
    assert_equal 0.80, result[:compact_threshold]
  end

  def test_all_keys_together
    result = params(max_tool_rounds: 5, doom_loop_threshold: 2, token_budget: 100, cost_budget: 1,
                    auto_compact: 'context_window')

    assert_equal %i[max_tool_rounds doom_loop_threshold token_budget cost_budget auto_compact compact_threshold].sort,
                 result.keys.sort
  end

  def test_invalid_value_raises_a_configuration_error
    error = assert_raises(AIA::ConfigurationError) { params(max_tool_rounds: -1) }

    assert_equal 'robot.max_tool_rounds must be a positive whole number, got -1', error.message
  end

  # --- problem / validate! ---------------------------------------------------

  def test_problem_accepts_valid_values
    assert_nil AIA::RobotSettings.problem(:auto_compact, 'context_window')
    assert_nil AIA::RobotSettings.problem(:compact_threshold, 1)
    assert_nil AIA::RobotSettings.problem(:context_window, 8192)
    assert_nil AIA::RobotSettings.problem(:cost_budget, 2)
    assert_nil AIA::RobotSettings.problem(:max_tool_rounds, nil)
  end

  def test_problem_rejects_unknown_compact_mode
    assert_equal "robot.auto_compact must be none or context_window, got \"always\"",
                 AIA::RobotSettings.problem(:auto_compact, 'always')
  end

  def test_problem_rejects_threshold_outside_zero_to_one
    assert_match(/compact_threshold must be a number greater than 0 and at most 1/,
                 AIA::RobotSettings.problem(:compact_threshold, 1.5))
    assert AIA::RobotSettings.problem(:compact_threshold, 0)
    assert AIA::RobotSettings.problem(:compact_threshold, 'half')
  end

  def test_problem_rejects_negative_and_non_integer_budgets
    assert AIA::RobotSettings.problem(:token_budget, -5)
    assert AIA::RobotSettings.problem(:token_budget, 1.5)
    assert AIA::RobotSettings.problem(:cost_budget, -0.01)
    assert AIA::RobotSettings.problem(:cost_budget, 0)
    assert AIA::RobotSettings.problem(:doom_loop_threshold, 0)
    assert AIA::RobotSettings.problem(:context_window, '8k')
  end

  def test_problem_ignores_unknown_keys
    assert_nil AIA::RobotSettings.problem(:bogus, -1)
  end

  def test_validate_names_every_problem_on_one_line
    error = assert_raises(AIA::ConfigurationError) do
      AIA::RobotSettings.validate!(token_budget: -1, cost_budget: -1)
    end

    assert_includes error.message, 'robot.token_budget'
    assert_includes error.message, 'robot.cost_budget'
    refute_includes error.message, "\n"
  end

  def test_compact_mode
    assert_equal :none, AIA::RobotSettings.compact_mode(nil)
    assert_equal :none, AIA::RobotSettings.compact_mode('none')
    assert_equal :none, AIA::RobotSettings.compact_mode(false)
    assert_equal :none, AIA::RobotSettings.compact_mode('off')
    assert_equal :context_window, AIA::RobotSettings.compact_mode(:context_window)
    assert_nil AIA::RobotSettings.compact_mode('sometimes')
  end

  def test_rebuild_note_names_the_key
    note = AIA::RobotSettings.rebuild_note('token_budget')

    assert_match(/robot\.token_budget applies to robots built from now on/, note)
    refute_includes note, "\n"
  end

  def test_rebuild_note_names_several_keys
    note = AIA::RobotSettings.rebuild_note(:token_budget, :cost_budget)

    assert_match(/\ANote: robot\.token_budget, robot\.cost_budget apply to robots built from now on/, note)
  end
end
