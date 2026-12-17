# frozen_string_literal: true

# test/aia/sandbox_setting_test.rb
#
# sandbox.enabled: robot_lab-sandbox loaded only when asked for, robot_lab's
# own sandbox.enabled turned on, and aia stopping when it is asked for but
# missing. robot_lab's config is a stand-in; the real gem (a development
# dependency) is loaded in one test, and the script executor it installs is
# put back afterwards.

require_relative '../test_helper'
require_relative '../../lib/aia'

class SandboxSettingTest < Minitest::Test
  def setup
    @lab      = OpenStruct.new(sandbox: OpenStruct.new(enabled: false))
    @executor = RobotLab::ScriptTool.executor
    @lines    = []
    AIA::Extensions.reset!
    AIA::Extensions.notifier = ->(line) { @lines << line }
  end

  def teardown
    RobotLab::ScriptTool.executor = @executor
    AIA::Extensions.reset!
  end

  def config(enabled)
    config = AIA::Config.new
    config.sandbox.enabled = enabled
    config
  end

  def test_unset_loads_nothing
    AIA::Extensions.loader = ->(_path) { flunk 'nothing should be required' }

    refute AIA::SandboxSetting.enable(config(false), lab_config: @lab)
    refute @lab.sandbox.enabled
    assert_empty @lines
  end

  def test_asked_for_and_missing_stops_aia_with_one_line
    AIA::Extensions.detector = ->(_ext) { false }
    AIA::Extensions.loader   = ->(path) { raise LoadError, "cannot load such file -- #{path}" }

    error = assert_raises(AIA::ConfigurationError) { AIA::SandboxSetting.enable(config(true), lab_config: @lab) }

    assert_match(/\Asandbox.enabled needs the robot_lab-sandbox gem.*gem install robot_lab-sandbox/, error.message)
    assert error.message.end_with?(' aia stops rather than run skill scripts unconfined.')
    refute_includes error.message, "\n"
    assert_empty @lines
  end

  def test_robot_labs_own_setting_asks_for_it_too
    @lab.sandbox.enabled = true
    AIA::Extensions.detector = ->(ext) { ext == :sandbox }

    assert AIA::SandboxSetting.enable(config(false), lab_config: @lab)
    assert_equal [:sandbox], AIA::Extensions.active
  end

  def test_the_real_gem_installs_its_executor_and_turns_robot_lab_sandbox_on
    assert AIA::SandboxSetting.enable(config(true), lab_config: @lab)

    assert_equal RobotLab::Sandbox::Executor, RobotLab::ScriptTool.executor
    assert @lab.sandbox.enabled
    assert RobotLab.extension_loaded?(:sandbox)
  end
end
