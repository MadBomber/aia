# frozen_string_literal: true

# test/aia/config_hooks_test.rb
#
# The hooks: config list (--hook). Handlers are registered on a registry of
# this test's own, never on robot_lab's global one.

require_relative '../test_helper'
require_relative '../../lib/aia'
require 'ostruct'

module ConfigHooksFixtures
  class ToolAudit < RobotLab::Hook
    def self.after_tool_call(ctx) = ctx
  end

  class RunTimer < RobotLab::Hook
    def self.after_run(ctx) = ctx
  end

  NotAHook = Class.new
end

class ConfigHooksTest < Minitest::Test
  def setup
    @registry = RobotLab::HookRegistry.new
  end

  def config(*names) = OpenStruct.new(hooks: names)

  def install(*names)
    AIA::ConfigHooks.install(config(*names), @registry)
  end

  def assert_config_error(message, *names)
    error = assert_raises(AIA::ConfigurationError) { install(*names) }
    assert_equal message, error.message
    assert_empty @registry.registrations
  end

  def test_registers_each_named_handler_in_order
    handlers = install('ConfigHooksFixtures::ToolAudit', '::ConfigHooksFixtures::RunTimer')

    assert_equal [ConfigHooksFixtures::ToolAudit, ConfigHooksFixtures::RunTimer], handlers
    assert_equal handlers, @registry.registrations.map(&:handler_class)
  end

  def test_an_empty_or_missing_list_registers_nothing
    assert_empty install
    assert_empty AIA::ConfigHooks.install(Object.new, @registry)
    assert_empty install(' ', '')
  end

  def test_names_are_stripped
    assert_equal ['ConfigHooksFixtures::ToolAudit'], AIA::ConfigHooks.names(config(' ConfigHooksFixtures::ToolAudit '))
  end

  def test_an_unknown_class_is_one_line_naming_require
    assert_config_error 'hooks: class ConfigHooksFixtures::Nope not found (load the file that defines it with --require)',
                        'ConfigHooksFixtures::Nope'
  end

  def test_a_name_that_is_not_a_constant_path_is_never_evaluated
    Object.expects(:const_get).never

    assert_config_error "hooks: 'system(\"rm -rf /\")' is not a Ruby class name", 'system("rm -rf /")'
  end

  def test_a_lowercase_name_is_not_a_class_name
    assert_config_error "hooks: 'tool_audit' is not a Ruby class name", 'tool_audit'
  end

  def test_a_class_that_is_not_a_hook_is_refused
    assert_config_error 'hooks: ConfigHooksFixtures::NotAHook is not a robot_lab hook handler (subclass RobotLab::Hook)',
                        'ConfigHooksFixtures::NotAHook'
  end

  def test_a_constant_that_is_not_a_class_is_refused
    assert_config_error 'hooks: RobotLab::VERSION is not a robot_lab hook handler (subclass RobotLab::Hook)',
                        'RobotLab::VERSION'
  end

  def test_a_hook_without_a_namespace_is_refused
    ConfigHooksFixtures::RunTimer.stubs(:namespace).returns(nil)

    assert_config_error 'hooks: ConfigHooksFixtures::RunTimer has no hook namespace (set self.namespace = :name)',
                        'ConfigHooksFixtures::RunTimer'
  end

  def test_a_handler_listed_twice_is_refused
    assert_config_error 'hooks: ::ConfigHooksFixtures::ToolAudit is listed more than once',
                        'ConfigHooksFixtures::ToolAudit', '::ConfigHooksFixtures::ToolAudit'
  end

  def test_a_handler_already_registered_is_refused
    @registry.on(ConfigHooksFixtures::RunTimer)

    error = assert_raises(AIA::ConfigurationError) { install('ConfigHooksFixtures::RunTimer') }
    assert_equal 'hooks: ConfigHooksFixtures::RunTimer is already registered', error.message
  end

  # Every name is checked before any handler is registered.
  def test_one_bad_name_registers_none
    assert_config_error 'hooks: class Nope not found (load the file that defines it with --require)',
                        'ConfigHooksFixtures::ToolAudit', 'Nope'
  end

  def test_the_config_reads_hooks_from_the_cli
    cfg = AIA::Config.new(overrides: { hooks: ['ConfigHooksFixtures::ToolAudit'] })

    assert_equal ['ConfigHooksFixtures::ToolAudit'], cfg.hooks
    assert_equal ['ConfigHooksFixtures::ToolAudit'], cfg.to_h[:hooks]
  end

  def test_the_config_defaults_to_no_hooks
    assert_equal [], AIA::Config.new.hooks
  end
end
