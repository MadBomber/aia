# frozen_string_literal: true

# lib/aia/hook_installer.rb
#
# aia's robot_lab hooks (LLMErrorCollector, GuardMonitor) are class-level
# handlers that must be registered exactly once. Extend a hook class with
# HookInstaller to give it .install!.

module AIA
  module HookInstaller
    # Register this hook on +registry+ once. robot_lab's global registry (the
    # default) is consulted by every Robot#run, including the robots a
    # Network runs in parallel threads.
    #
    # @param registry [RobotLab::HookRegistry]
    def install!(registry = RobotLab.hooks)
      return if registry.registrations.any? { |reg| reg.handler_class == self }

      registry.on(self)
    end
  end
end
