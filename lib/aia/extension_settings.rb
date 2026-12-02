# frozen_string_literal: true

# lib/aia/extension_settings.rb
#
# Reads and checks the settings that turn on an optional robot_lab
# extension gem (see Extensions):
#
#   audit:
#     db: ~            # SQLite file for robot_lab-audit (--audit-db PATH)
#   memory:
#     durable: false   # robot_lab-durable (--[no-]durable-memory)
#   sandbox:
#     enabled: false   # robot_lab-sandbox (--[no-]sandbox)
#   skills:
#     mode: inline     # inline | auto (--skills-mode MODE)
#
# All four are read once, when aia starts.

require_relative 'errors'

module AIA
  module ExtensionSettings
    SKILL_MODES = %w[inline auto].freeze

    # The /config keys read only at startup.
    STARTUP_KEYS = %w[audit.db memory.durable sandbox.enabled skills.mode].freeze

    NEXT_SESSION_NOTE = 'Note: audit.db, memory.durable, sandbox.enabled and skills.mode are read when aia ' \
                        'starts; this change applies from the next session.'

    module_function

    # The value at +section+.+key+, or nil when the config has no such
    # section (a test double, an old config).
    #
    # @param config [AIA::Config]
    # @param section [Symbol]
    # @param key [Symbol]
    # @return [Object, nil]
    def value(config, section, key)
      found = config.respond_to?(section) ? config.public_send(section) : nil
      found.respond_to?(:to_h) ? found.to_h.transform_keys(&:to_sym)[key] : nil
    end

    # The audit database path, expanded; nil when audit.db is not set.
    #
    # @param config [AIA::Config]
    # @return [String, nil]
    def audit_db(config)
      path = value(config, :audit, :db).to_s.strip
      path.empty? ? nil : File.expand_path(path)
    end

    # @param config [AIA::Config]
    def durable?(config)
      value(config, :memory, :durable) == true
    end

    # @param config [AIA::Config]
    def sandbox?(config)
      value(config, :sandbox, :enabled) == true
    end

    # @param config [AIA::Config]
    # @return [String] one of SKILL_MODES
    def skills_mode(config)
      mode = value(config, :skills, :mode).to_s.strip.downcase
      SKILL_MODES.include?(mode) ? mode : 'inline'
    end

    # @param config [AIA::Config]
    # @raise [AIA::ConfigurationError] naming every invalid value
    def validate!(config)
      found = problems(config)
      raise ConfigurationError, found.join('; ') unless found.empty?
    end

    # What is wrong with the settings, one phrase each.
    #
    # @param config [AIA::Config]
    # @return [Array<String>]
    def problems(config)
      [
        boolean_problem('memory.durable', value(config, :memory, :durable)),
        boolean_problem('sandbox.enabled', value(config, :sandbox, :enabled)),
        mode_problem(value(config, :skills, :mode)),
        db_problem(value(config, :audit, :db))
      ].compact
    end

    # What is wrong with the value /config is setting for +key+, or nil
    # (also nil for a key that is not one of STARTUP_KEYS).
    #
    # @param key [String] e.g. "skills.mode"
    # @param value [Object]
    # @return [String, nil]
    def problem(key, value)
      case key
      when 'memory.durable', 'sandbox.enabled' then boolean_problem(key, value)
      when 'skills.mode' then mode_problem(value)
      when 'audit.db' then db_problem(value)
      end
    end

    # @return [String, nil]
    def boolean_problem(key, value)
      "#{key} must be true or false, got #{value.inspect}" unless [true, false, nil].include?(value)
    end

    # @return [String, nil]
    def mode_problem(mode)
      known = mode.nil? || SKILL_MODES.include?(mode.to_s.strip.downcase)
      "skills.mode must be #{SKILL_MODES.join(' or ')}, got #{mode.inspect}" unless known
    end

    # @return [String, nil]
    def db_problem(path)
      "audit.db must be a file path, got #{path.inspect}" unless path.nil? || path.is_a?(String)
    end
  end
end
