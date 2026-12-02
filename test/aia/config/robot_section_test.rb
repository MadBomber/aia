# frozen_string_literal: true

# test/aia/config/robot_section_test.rb
#
# The robot: config section reaches AIA.config from every source: defaults,
# environment variables, CLI options, prompt front matter (config:) and the
# config validator.

require_relative '../../test_helper'
require_relative '../../../lib/aia'
require 'ostruct'

class RobotSectionTest < Minitest::Test
  ENV_KEYS = %w[AIA_ROBOT__MAX_TOOL_ROUNDS AIA_ROBOT__COST_BUDGET AIA_ROBOT__AUTO_COMPACT AIA_ROBOT__TOKEN_BUDGET].freeze

  def setup
    @saved_env = ENV_KEYS.to_h { [it, ENV.fetch(it, nil)] }
  end

  def teardown
    @saved_env.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
  end

  def parse(*argv)
    options = {}
    AIA::CLIParser.send(:create_option_parser, options).parse!(argv)
    options
  end

  # --- defaults and environment -------------------------------------------

  def test_defaults
    robot = AIA::Config.new.robot

    assert_instance_of MywayConfig::ConfigSection, robot
    assert_equal 'none', robot.auto_compact
    assert_in_delta 0.80, robot.compact_threshold
    %i[context_window max_tool_rounds doom_loop_threshold token_budget cost_budget].each do |key|
      assert_nil robot[key], "robot.#{key}"
    end
  end

  def test_robot_section_is_in_the_dump
    assert AIA::Config.new.to_h.key?(:robot)
  end

  def test_environment_variables_are_typed
    ENV['AIA_ROBOT__MAX_TOOL_ROUNDS'] = '7'
    ENV['AIA_ROBOT__TOKEN_BUDGET']    = '20000'
    ENV['AIA_ROBOT__COST_BUDGET']     = '0.5'
    ENV['AIA_ROBOT__AUTO_COMPACT']    = 'context_window'

    robot = AIA::Config.new.robot

    assert_equal 7, robot.max_tool_rounds
    assert_equal 20_000, robot.token_budget
    assert_in_delta 0.5, robot.cost_budget
    assert_equal 'context_window', robot.auto_compact
  end

  def test_an_empty_environment_variable_means_unset
    ENV['AIA_ROBOT__TOKEN_BUDGET'] = ''
    ENV['AIA_ROBOT__MAX_TOOL_ROUNDS'] = '  '
    config = AIA::Config.new

    assert_nil AIA::ConfigValidator.validate_robot_settings(config)
    assert_empty AIA::RobotFactory.infra_params(config)
  end

  def test_a_zero_environment_variable_is_still_rejected
    ENV['AIA_ROBOT__TOKEN_BUDGET'] = '0'

    error = assert_raises(AIA::ConfigurationError) { AIA::ConfigValidator.validate_robot_settings(AIA::Config.new) }
    assert_includes error.message, 'robot.token_budget must be a positive whole number of tokens, got 0'
  end

  # --- CLI --------------------------------------------------------------------

  def test_cli_options
    options = parse('--max-tool-rounds', '5', '--token-budget', '1000', '--cost-budget', '0.25')

    assert_equal({ max_tool_rounds: 5, token_budget: 1000, cost_budget: 0.25 }, options)
  end

  def test_auto_compact_is_an_on_off_flag
    assert_equal 'context_window', parse('--auto-compact')[:auto_compact]
    assert_equal 'none', parse('--no-auto-compact')[:auto_compact]
  end

  # --auto-compact takes no value, so a prompt id after it stays a prompt id.
  def test_auto_compact_leaves_the_next_argument_alone
    argv = %w[--auto-compact my_prompt notes.txt]
    options = {}
    AIA::CLIParser.send(:create_option_parser, options).parse!(argv)

    assert_equal 'context_window', options[:auto_compact]
    assert_equal %w[my_prompt notes.txt], argv
  end

  def test_cli_options_land_in_the_robot_section
    config = AIA::Config.new(overrides: { max_tool_rounds: 5, auto_compact: 'context_window', cost_budget: 0.25 })

    assert_equal 5, config.robot.max_tool_rounds
    assert_equal 'context_window', config.robot.auto_compact
    assert_in_delta 0.25, config.robot.cost_budget
  end

  # --- front matter -------------------------------------------------------------

  def test_front_matter_config_section_sets_robot_keys
    config = AIA::Config.new
    AIA.stubs(:config).returns(config)
    parsed = PM.parse_string("---\nconfig:\n  robot:\n    max_tool_rounds: 5\n    auto_compact: context_window\n---\nHi\n")

    AIA::PromptHandler.new.apply_metadata_config(parsed)

    assert_equal 5, config.robot.max_tool_rounds
    assert_equal({ max_tool_rounds: 5, auto_compact: :context_window, compact_threshold: 0.80 },
                 AIA::RobotFactory.infra_params(config))
  end

  # --- validator ----------------------------------------------------------------

  def test_validator_rejects_invalid_robot_settings
    config = OpenStruct.new(robot: { token_budget: -1 })

    error = assert_raises(AIA::ConfigurationError) { AIA::ConfigValidator.validate_robot_settings(config) }
    assert_equal 'robot.token_budget must be a positive whole number of tokens, got -1', error.message
  end

  def test_yaml_off_means_no_compaction
    config = AIA::Config.new
    config.robot.auto_compact = YAML.safe_load("auto_compact: off")['auto_compact']

    assert_equal false, config.robot.auto_compact
    assert_nil AIA::ConfigValidator.validate_robot_settings(config)
    assert_empty AIA::RobotFactory.infra_params(config)
  end

  def test_validator_accepts_defaults
    assert_nil AIA::ConfigValidator.validate_robot_settings(AIA::Config.new)
  end
end
