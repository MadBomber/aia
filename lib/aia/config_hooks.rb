# frozen_string_literal: true

# lib/aia/config_hooks.rb
#
# The hooks: config list (--hook CLASS): robot_lab hook handlers, named by
# class, that every robot aia builds runs through. Session installs them
# once the --require libraries that define them are loaded.
#
# A handler is accepted on the terms RobotLab::HookRegistry#on sets: a class
# that subclasses RobotLab::Hook and has a namespace (named classes get one
# from their name). Names are looked up with Object.const_get after they are
# checked to be a constant path, never evaluated. Every name is checked
# before any handler is registered, so a bad list registers nothing.

module AIA
  module ConfigHooks
    CONSTANT_PATH = /\A(?:::)?[A-Z]\w*(?:::[A-Z]\w*)*\z/

    module_function

    # Register the handlers +config+ names on +registry+.
    #
    # @param config [AIA::Config]
    # @param registry [RobotLab::HookRegistry]
    # @return [Array<Class>] the handlers registered
    # @raise [AIA::ConfigurationError] naming the first entry that is wrong
    def install(config, registry = RobotLab.hooks)
      handlers = resolve_all(names(config), registry)
      handlers.each { HookInstaller.register(it, registry) }
      handlers
    end

    # The handler class names in +config+, blanks dropped.
    #
    # @param config [AIA::Config]
    # @return [Array<String>]
    def names(config)
      list = config.respond_to?(:hooks) ? config.hooks : nil
      Array(list).map { it.to_s.strip }.reject(&:empty?)
    end

    # The classes +names+ name, in order.
    #
    # @param names [Array<String>]
    # @param registry [RobotLab::HookRegistry] a handler already on it is a duplicate
    # @return [Array<Class>]
    # @raise [AIA::ConfigurationError]
    def resolve_all(names, registry)
      names.each_with_object([]) do |name, handlers|
        handler = resolve(name)
        raise ConfigurationError, "hooks: #{name} is listed more than once" if handlers.include?(handler)
        raise ConfigurationError, "hooks: #{name} is already registered" if HookInstaller.registered?(handler, registry)

        handlers << handler
      end
    end

    # The hook handler class +name+ names.
    #
    # @param name [String] a constant path such as "MyHooks::ToolAudit"
    # @return [Class]
    # @raise [AIA::ConfigurationError]
    def resolve(name)
      raise ConfigurationError, "hooks: '#{name}' is not a Ruby class name" unless name.match?(CONSTANT_PATH)

      handler = lookup(name)
      raise ConfigurationError, "hooks: class #{name} not found (load the file that defines it with --require)" unless handler

      problem = problem(handler)
      raise ConfigurationError, "hooks: #{name} #{problem}" if problem

      handler
    end

    # The constant +name+ names, or nil when it is not defined.
    #
    # @param name [String] a checked constant path
    # @return [Object, nil]
    def lookup(name)
      Object.const_get(name.delete_prefix('::'))
    rescue NameError
      nil
    end

    # Why +handler+ cannot be registered as a hook, or nil when it can.
    #
    # @param handler [Object]
    # @return [String, nil]
    def problem(handler)
      return 'is not a robot_lab hook handler (subclass RobotLab::Hook)' unless handler.is_a?(Class) && handler < RobotLab::Hook

      'has no hook namespace (set self.namespace = :name)' if handler.namespace.nil?
    end
  end
end
