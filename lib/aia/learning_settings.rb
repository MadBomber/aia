# frozen_string_literal: true

# lib/aia/learning_settings.rb
#
# Reads and checks the learnings: config section:
#
#   learnings:
#     enabled: false   # persist and reload learnings across sessions
#     scope: global    # global | project | role
#     max: 20          # most learnings kept per scope
#     dir: ~           # default <paths.aia_dir>/learnings
#
# and builds the LearningStore a session uses (see Learnings).

require_relative 'learning_scope'
require_relative 'learning_store'

module AIA
  module LearningSettings
    DISABLED_NOTE = 'Note: learnings are kept for this session only; set learnings.enabled: true ' \
                    '(or pass --learnings) to save them across sessions.'

    NEXT_SESSION_NOTE = 'Note: learnings.* settings are read when aia starts; ' \
                        'this change applies from the next session.'

    module_function

    # The learnings: section as a Hash with symbol keys ({} when absent).
    #
    # @param config [AIA::Config, #learnings]
    # @return [Hash{Symbol => Object}]
    def values(config)
      section = config.respond_to?(:learnings) ? config.learnings : nil
      section.respond_to?(:to_h) ? section.to_h.transform_keys(&:to_sym) : {}
    end

    # @param config [AIA::Config]
    def enabled?(config)
      values(config)[:enabled] == true
    end

    # @param config [AIA::Config]
    # @return [String] one of LearningScope::SCOPES
    def scope(config)
      word = values(config)[:scope].to_s.strip.downcase
      word.empty? ? 'global' : word
    end

    # @param config [AIA::Config]
    # @return [Integer]
    def max(config)
      values(config)[:max] || LearningStore::DEFAULT_MAX
    end

    # The directory holding the learnings files: learnings.dir (a relative
    # one is taken from the current directory, as the other path settings
    # are), else <paths.aia_dir>/learnings.
    #
    # @param config [AIA::Config]
    # @return [String]
    def dir(config)
      configured = values(config)[:dir].to_s.strip
      return File.expand_path(configured) unless configured.empty?

      File.join(File.expand_path(config.paths.aia_dir.to_s), 'learnings')
    end

    # The active role id without the roles prefix ("roles/coder" -> "coder").
    #
    # @param config [AIA::Config]
    # @return [String, nil]
    def role(config)
      prompts = config.prompts
      role    = prompts.role.to_s.strip
      prefix  = prompts.roles_prefix.to_s
      prefix.empty? ? role : role.delete_prefix("#{prefix}/")
    end

    # @param config [AIA::Config]
    # @param cwd [String]
    # @return [LearningScope::Resolved]
    def resolve_scope(config, cwd: Dir.pwd)
      LearningScope.resolve(scope(config), cwd: cwd, role: role(config))
    end

    # The store for +config+'s scope. aia keeps its own directory 0700; a
    # directory named with learnings.dir is created 0700 but an existing one
    # is left as it is.
    #
    # @param config [AIA::Config]
    # @param resolved [LearningScope::Resolved]
    # @return [LearningStore]
    def store_for(config, resolved = resolve_scope(config))
      LearningStore.new(dir: dir(config), key: resolved.key, max: max(config),
                        title: "aia learnings (#{resolved.label})", dir_mode: own_dir?(config) ? :private : :as_is)
    end

    # True when the learnings directory is aia's default one.
    def own_dir?(config)
      values(config)[:dir].to_s.strip.empty?
    end

    # @param config [AIA::Config]
    # @raise [AIA::ConfigurationError] naming every invalid value
    def validate!(config)
      found = problems(values(config))
      raise ConfigurationError, found.join('; ') unless found.empty?
    end

    # What is wrong with the learnings: values, one phrase each.
    #
    # @param settings [Hash] from #values
    # @return [Array<String>]
    def problems(settings)
      [enabled_problem(settings[:enabled]), scope_problem(settings[:scope]), max_problem(settings[:max])].compact
    end

    # @return [String, nil]
    def enabled_problem(enabled)
      "learnings.enabled must be true or false, got #{enabled.inspect}" unless [true, false, nil].include?(enabled)
    end

    # @return [String, nil]
    def scope_problem(scope)
      return nil if scope.nil? || LearningScope::SCOPES.include?(scope.to_s.strip.downcase)

      "learnings.scope must be #{LearningScope::SCOPES.join(', ')}, got #{scope.inspect}"
    end

    # @return [String, nil]
    def max_problem(max)
      "learnings.max must be a positive whole number, got #{max.inspect}" unless max.nil? || (max.is_a?(Integer) && max.positive?)
    end
  end
end
