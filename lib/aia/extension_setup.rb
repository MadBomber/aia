# frozen_string_literal: true

# lib/aia/extension_setup.rb
#
# Turns on, once per session and before any robot is built, the optional
# robot_lab extension gems the config asks for (see Extensions). With none
# of their settings on, nothing is loaded and nothing is printed. The
# document index (/index, /recall) needs no setting: its gem is loaded the
# first time one of those directives runs.

require_relative 'audit_log'

module AIA
  module ExtensionSetup
    module_function

    # @param config [AIA::Config]
    # @return [Array<Symbol>] the integrations now active
    def start(config)
      AuditLog.enable(config)
      Extensions.active
    end
  end
end
