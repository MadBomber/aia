# frozen_string_literal: true

# test/aia/config/learnings_section_test.rb
#
# The learnings: config section: defaults, environment variables, CLI
# options, /config, the validator, and LearningSettings' readers.

require_relative '../../test_helper'
require_relative '../../../lib/aia'
require 'ostruct'

class LearningsSectionTest < Minitest::Test
  ENV_KEYS = %w[AIA_LEARNINGS__ENABLED AIA_LEARNINGS__SCOPE AIA_LEARNINGS__MAX].freeze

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

  def settings(**values)
    OpenStruct.new(learnings: values, paths: OpenStruct.new(aia_dir: '/home/me/.config/aia'),
                   prompts: OpenStruct.new(role: '', roles_prefix: 'roles'))
  end

  # --- defaults and environment -------------------------------------------

  def test_defaults
    config = AIA::Config.new

    assert_equal({ enabled: false, scope: 'global', max: 20, dir: nil }, config.learnings.to_h)
    refute AIA::LearningSettings.enabled?(config)
    assert AIA::Config.new.to_h.key?(:learnings)
  end

  def test_environment_variables_are_typed
    ENV['AIA_LEARNINGS__ENABLED'] = 'true'
    ENV['AIA_LEARNINGS__SCOPE']   = 'project'
    ENV['AIA_LEARNINGS__MAX']     = '5'

    config = AIA::Config.new

    assert AIA::LearningSettings.enabled?(config)
    assert_equal 'project', AIA::LearningSettings.scope(config)
    assert_equal 5, AIA::LearningSettings.max(config)
  end

  # --- CLI --------------------------------------------------------------------

  def test_cli_options
    assert_equal({ learnings_enabled: true, learnings_scope: 'role' }, parse('--learnings', '--learnings-scope', 'role'))
    assert_equal({ learnings_enabled: false }, parse('--no-learnings'))
  end

  def test_an_unknown_scope_is_a_parse_error
    assert_raises(OptionParser::InvalidArgument) { parse('--learnings-scope', 'galaxy') }
  end

  # Neither option takes an optional argument, so a prompt id stays a prompt id.
  def test_options_leave_the_prompt_id_alone
    argv = %w[--learnings my_prompt --learnings-scope project notes.txt]
    AIA::CLIParser.send(:create_option_parser, {}).parse!(argv)

    assert_equal %w[my_prompt notes.txt], argv
  end

  def test_cli_options_land_in_the_learnings_section
    config = AIA::Config.new(overrides: { learnings_enabled: true, learnings_scope: 'project' })

    assert_equal true, config.learnings.enabled
    assert_equal 'project', config.learnings.scope
  end

  # --- readers ------------------------------------------------------------------

  def test_dir_defaults_under_the_aia_dir
    assert_equal '/home/me/.config/aia/learnings', AIA::LearningSettings.dir(settings)
    assert_equal File.expand_path('~/notes'), AIA::LearningSettings.dir(settings(dir: '~/notes'))
  end

  def test_scope_and_max_fall_back_to_defaults
    assert_equal 'global', AIA::LearningSettings.scope(settings(scope: ' '))
    assert_equal 'role', AIA::LearningSettings.scope(settings(scope: 'Role'))
    assert_equal 20, AIA::LearningSettings.max(settings)
    assert_equal({}, AIA::LearningSettings.values(Object.new))
  end

  def test_role_drops_the_roles_prefix
    config = settings
    config.prompts.role = 'roles/coder'

    assert_equal 'coder', AIA::LearningSettings.role(config)
    config.prompts.roles_prefix = ''
    assert_equal 'roles/coder', AIA::LearningSettings.role(config)
  end

  def test_store_for_uses_the_scope_key
    config = settings(scope: 'role', max: 3)
    config.prompts.role = 'roles/coder'

    store = AIA::LearningSettings.store_for(config)

    assert_equal '/home/me/.config/aia/learnings/role-coder.md', store.path
    assert_equal 3, store.max
  end

  # --- validation ---------------------------------------------------------------

  def test_validator_accepts_defaults
    assert_nil AIA::LearningSettings.validate!(AIA::Config.new)
  end

  def test_each_problem_is_one_phrase
    assert_equal ['learnings.enabled must be true or false, got "yes"',
                  'learnings.scope must be global, project, role, got "galaxy"',
                  'learnings.max must be a positive whole number, got 0'],
                 AIA::LearningSettings.problems(enabled: 'yes', scope: 'galaxy', max: 0)
  end

  def test_validate_raises_one_line
    error = assert_raises(AIA::ConfigurationError) { AIA::LearningSettings.validate!(settings(max: -1, scope: 'x')) }

    assert_equal 'learnings.scope must be global, project, role, got "x"; ' \
                 'learnings.max must be a positive whole number, got -1', error.message
  end

  def test_the_config_validator_checks_the_section
    config = AIA::Config.new
    config.learnings.max = 0

    error = assert_raises(AIA::ConfigurationError) { AIA::ConfigValidator.validate_learnings_settings(config) }
    assert_equal 'learnings.max must be a positive whole number, got 0', error.message
  end

  # --- /config ------------------------------------------------------------------

  def test_config_directive_checks_and_notes_learnings_changes
    config = AIA::Config.new
    AIA.stubs(:config).returns(config)
    directives = AIA::ConfigurationDirectives.new

    _, err = capture_io { directives.config(['learnings.max', '0']) }
    assert_equal 20, config.learnings[:max]
    assert_includes err, 'Warning: learnings.max must be a positive whole number, got 0'

    # learnings.max is the setting, not Enumerable#max of the section
    out, = capture_io { directives.config(['learnings.max']) }
    assert_match(/learnings\.max.*20/m, out)

    _, err = capture_io { directives.config(['learnings.enabled', 'true']) }
    assert_equal true, config.learnings.enabled
    assert_includes err, 'applies from the next session'
  end
end
