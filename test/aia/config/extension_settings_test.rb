# frozen_string_literal: true

# test/aia/config/extension_settings_test.rb
#
# The settings that turn on an optional extension gem: audit.db,
# memory.durable, sandbox.enabled and skills.mode. Defaults, environment
# variables, CLI options, the validator and /config.

require_relative '../../test_helper'
require_relative '../../../lib/aia'

class ExtensionSettingsTest < Minitest::Test
  ENV_KEYS = %w[AIA_AUDIT__DB AIA_MEMORY__DURABLE AIA_SANDBOX__ENABLED AIA_SKILLS__MODE].freeze

  def setup
    @saved_env = ENV_KEYS.to_h { [it, ENV.fetch(it, nil)] }
    ENV_KEYS.each { ENV.delete(it) }
  end

  def teardown
    @saved_env.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
  end

  def parse(*argv)
    options = {}
    AIA::CLIParser.send(:create_option_parser, options).parse!(argv)
    options
  end

  def test_defaults_turn_nothing_on
    config = AIA::Config.new

    assert_nil AIA::ExtensionSettings.audit_db(config)
    refute AIA::ExtensionSettings.durable?(config)
    refute AIA::ExtensionSettings.sandbox?(config)
    assert_equal 'inline', AIA::ExtensionSettings.skills_mode(config)
    assert_empty AIA::ExtensionSettings.problems(config)
    assert_equal %i[audit memory sandbox].to_h { [it, config.to_h[it]] },
                 { audit: { db: nil }, memory: { durable: false }, sandbox: { enabled: false } }
  end

  def test_environment_variables_are_typed
    ENV['AIA_AUDIT__DB']        = '~/audit.db'
    ENV['AIA_MEMORY__DURABLE']  = 'true'
    ENV['AIA_SANDBOX__ENABLED'] = 'true'
    ENV['AIA_SKILLS__MODE']     = 'auto'

    config = AIA::Config.new

    assert_equal File.expand_path('~/audit.db'), AIA::ExtensionSettings.audit_db(config)
    assert AIA::ExtensionSettings.durable?(config)
    assert AIA::ExtensionSettings.sandbox?(config)
    assert_equal 'auto', AIA::ExtensionSettings.skills_mode(config)
  end

  def test_a_blank_audit_db_is_unset
    ENV['AIA_AUDIT__DB'] = '  '

    assert_nil AIA::ExtensionSettings.audit_db(AIA::Config.new)
  end

  def test_cli_options
    assert_equal({ audit_db: 'a.db', durable_memory: true, sandbox_enabled: true, skills_mode: 'auto' },
                 parse('--audit-db', 'a.db', '--durable-memory', '--sandbox', '--skills-mode', 'auto'))
    assert_equal({ durable_memory: false, sandbox_enabled: false }, parse('--no-durable-memory', '--no-sandbox'))
    assert_raises(OptionParser::InvalidArgument) { parse('--skills-mode', 'sometimes') }
  end

  # No option takes an optional argument, so a prompt id stays a prompt id.
  def test_options_leave_the_prompt_id_alone
    argv = %w[--sandbox my_prompt --durable-memory notes.txt]
    parse(*argv.dup)
    AIA::CLIParser.send(:create_option_parser, {}).parse!(argv)

    assert_equal %w[my_prompt notes.txt], argv
  end

  def test_cli_options_land_in_their_sections
    config = AIA::Config.new(overrides: { audit_db: '/x/a.db', durable_memory: true, sandbox_enabled: true, skills_mode: 'auto' })

    assert_equal '/x/a.db', config.audit.db
    assert_equal true, config.memory.durable
    assert_equal true, config.sandbox.enabled
    assert_equal 'auto', config.skills.mode
  end

  def test_readers_tolerate_a_config_without_the_sections
    assert_nil AIA::ExtensionSettings.audit_db(Object.new)
    assert_equal 'inline', AIA::ExtensionSettings.skills_mode(Object.new)
  end

  def test_each_problem_is_one_phrase
    config = AIA::Config.new
    config.memory.durable = 'yes'
    config.sandbox.enabled = 1
    config.skills.mode = 'magic'
    config.audit.db = 3

    assert_equal ['memory.durable must be true or false, got "yes"', 'sandbox.enabled must be true or false, got 1',
                  'skills.mode must be inline or auto, got "magic"', 'audit.db must be a file path, got 3'],
                 AIA::ExtensionSettings.problems(config)
    error = assert_raises(AIA::ConfigurationError) { AIA::ConfigValidator.validate_extension_settings(config) }
    assert_includes error.message, 'skills.mode must be inline or auto'
  end

  def test_problem_for_one_key
    assert_nil AIA::ExtensionSettings.problem('skills.mode', 'AUTO')
    assert_nil AIA::ExtensionSettings.problem('llm.temperature', 'hot')
    assert_equal 'sandbox.enabled must be true or false, got "maybe"', AIA::ExtensionSettings.problem('sandbox.enabled', 'maybe')
    assert_equal 'audit.db must be a file path, got 1', AIA::ExtensionSettings.problem('audit.db', 1)
  end

  def test_config_directive_checks_and_notes_startup_keys
    config = AIA::Config.new
    AIA.stubs(:config).returns(config)
    directives = AIA::ConfigurationDirectives.new

    _, err = capture_io { directives.config(%w[skills.mode magic]) }
    assert_equal 'inline', config.skills.mode
    assert_includes err, 'Warning: skills.mode must be inline or auto, got "magic"'

    _, err = capture_io { directives.config(%w[skills_mode auto]) }
    assert_equal 'auto', config.skills.mode
    assert_includes err, AIA::ExtensionSettings::NEXT_SESSION_NOTE

    _, err = capture_io { directives.config(%w[sandbox.enabled true]) }
    assert_equal true, config.sandbox.enabled
    assert_includes err, 'applies from the next session'

    _, err = capture_io { directives.config(%w[llm.temperature 0.5]) }
    refute_includes err, 'next session'
  end
end
