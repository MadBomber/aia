# frozen_string_literal: true

# lib/aia/hook_installer.rb
#
# aia's robot_lab hooks (LLMErrorCollector, GuardMonitor, TurnRecorder) are
# class-level handlers that must be registered exactly once. Extend a hook
# class with HookInstaller to give it .install!; HookInstaller.register does
# the same for a handler aia doesn't define (RobotLab::Narrator, the hooks:
# config list).

module AIA
  module HookInstaller
    # Register +handler+ on +registry+ unless it is there already. robot_lab's
    # global registry (the default) is consulted by every Robot#run,
    # including the robots a Network runs in parallel threads.
    #
    # @param handler [Class] a RobotLab::Hook subclass
    # @param registry [RobotLab::HookRegistry]
    # @return [RobotLab::HookRegistry::Registration, nil] nil when it was registered already
    def self.register(handler, registry = RobotLab.hooks)
      return nil if registered?(handler, registry)

      registry.on(handler)
    end

    # @param handler [Class]
    # @param registry [RobotLab::HookRegistry]
    def self.registered?(handler, registry = RobotLab.hooks)
      registry.registrations.any? { |reg| reg.handler_class == handler }
    end

    # Register this hook on +registry+ once.
    #
    # @param registry [RobotLab::HookRegistry]
    # @return [RobotLab::HookRegistry::Registration, nil] nil when it was registered already
    def install!(registry = RobotLab.hooks)
      HookInstaller.register(self, registry)
    end
  end
end
