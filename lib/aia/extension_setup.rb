# frozen_string_literal: true

# lib/aia/extension_setup.rb
#
# Turns on, once per session and before any robot is built, the optional
# robot_lab extension gems the config asks for (see Extensions). With none
# of their settings on, nothing is loaded and nothing is printed. The
# document index (/index, /recall) needs no setting: its gem is loaded the
# first time one of those directives runs.

require_relative 'audit_log'
require_relative 'sandbox_setting'
require_relative 'durable_memory'
require_relative 'skills_auto'

module AIA
  module ExtensionSetup
    module_function

    # @param config [AIA::Config]
    # @return [Array<Symbol>] the integrations now active
    # @raise [AIA::ConfigurationError] sandbox.enabled without its gem
    def start(config)
      AuditLog.enable(config)
      # Before skills: the skills note says whether scripts are confined.
      SandboxSetting.enable(config)
      DurableMemory.start(config)
      SkillsAuto.start(config)
      Extensions.active
    end
  end
end
