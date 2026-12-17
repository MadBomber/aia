# frozen_string_literal: true

# test/aia/extension_setup_test.rb
#
# ExtensionSetup.start: with no extension setting on nothing is loaded or
# printed; otherwise each integration is turned on in order (the sandbox
# before skills, whose note says whether scripts are confined).

require_relative '../test_helper'
require_relative '../../lib/aia'

class ExtensionSetupTest < Minitest::Test
  def setup
    @lines = []
    AIA::Extensions.reset!
    AIA::Extensions.notifier = ->(line) { @lines << line }
    [AIA::AuditLog, AIA::DurableMemory, AIA::SkillsAuto].each(&:reset!)
  end

  def teardown
    AIA::Extensions.reset!
    [AIA::AuditLog, AIA::DurableMemory, AIA::SkillsAuto].each(&:reset!)
  end

  def test_with_the_defaults_nothing_is_loaded_or_said
    AIA::Extensions.loader = ->(_path) { flunk 'nothing should be required' }
    lab = OpenStruct.new(sandbox: OpenStruct.new(enabled: false))
    RobotLab.stubs(:config).returns(lab)

    assert_empty AIA::ExtensionSetup.start(AIA::Config.new)
    assert_empty @lines
    refute lab.sandbox.enabled
  end

  def test_each_integration_in_order
    config = AIA::Config.new
    order  = sequence('extensions')
    AIA::AuditLog.expects(:enable).with(config).in_sequence(order)
    AIA::SandboxSetting.expects(:enable).with(config).in_sequence(order)
    AIA::DurableMemory.expects(:start).with(config).in_sequence(order)
    AIA::SkillsAuto.expects(:start).with(config).in_sequence(order)

    AIA::ExtensionSetup.start(config)
  end
end
