# frozen_string_literal: true

# lib/aia/sandbox_setting.rb
#
# sandbox.enabled: true (--sandbox, AIA_SANDBOX__ENABLED) loads
# robot_lab-sandbox, which makes itself robot_lab's script executor when it
# loads, and turns on robot_lab's own sandbox.enabled. The gem is also
# loaded when robot_lab's config already has sandbox.enabled: true
# (~/.config/robot_lab/config.yml, ROBOT_LAB_SANDBOX__ENABLED), since that
# setting does nothing without it. The limits (fs_read, fs_write, network,
# timeout) stay robot_lab's sandbox.* settings; aia does not copy them.
#
# It only matters for AgentSkill scripts, which robot_lab runs as tools in
# skills.mode: auto. On macOS each script runs under a deny-by-default
# sandbox-exec (Seatbelt) profile; elsewhere the gem passes scripts through
# unconfined and logs a warning.
#
# Asked for and missing, the gem is an error: aia stops rather than run
# skill scripts unconfined when confinement was asked for.

require_relative 'extensions'
require_relative 'extension_settings'
require_relative 'errors'

module AIA
  module SandboxSetting
    OUTCOME = 'aia stops rather than run skill scripts unconfined.'

    module_function

    # Load the gem and turn robot_lab's sandbox on when it is asked for.
    #
    # @param config [AIA::Config]
    # @param lab_config [#sandbox] robot_lab's config
    # @return [Boolean] whether the sandbox is on
    # @raise [AIA::ConfigurationError] when it is asked for and the gem is missing
    def enable(config, lab_config: RobotLab.config) # rubocop:disable Naming/PredicateMethod -- turns it on; the Boolean says whether it did
      section = lab_config.respond_to?(:sandbox) ? lab_config.sandbox : nil
      return false unless ExtensionSettings.sandbox?(config) || section&.enabled == true

      problem = Extensions.problem(:sandbox, setting: 'sandbox.enabled', outcome: OUTCOME)
      raise ConfigurationError, problem if problem

      section&.enabled = true
      Extensions.activate(:sandbox)
      true
    end
  end
end
