# frozen_string_literal: true

# lib/aia/robot_settings.rb
#
# The robot: config section holds the guards robot_lab applies to a robot:
# automatic context compaction, the tool-call limit, doom-loop sensitivity,
# and token/cost budgets. RobotSettings reads and checks those values and
# turns them into RobotLab::RunConfig fields. Only keys that are set produce
# a field, so with the defaults the RunConfig aia builds is unchanged.

require_relative 'auto_compactor'

module AIA
  module RobotSettings
    KEYS = %i[auto_compact compact_threshold context_window max_tool_rounds
              doom_loop_threshold token_budget cost_budget].freeze

    # Keys whose value goes to RunConfig unchanged.
    PASSTHROUGH = %i[max_tool_rounds doom_loop_threshold token_budget cost_budget].freeze

    COMPACT_MODES     = %i[none context_window].freeze
    DEFAULT_THRESHOLD = 0.80

    POSITIVE_INTEGER = ->(value) { value.is_a?(Integer) && value.positive? }
    POSITIVE_NUMBER  = ->(value) { value.is_a?(Numeric) && value.positive? }
    FRACTION         = ->(value) { value.is_a?(Numeric) && value.positive? && value <= 1 }

    # key => [check, what the value must be]
    RULES = {
      compact_threshold:   [FRACTION,         'a number greater than 0 and at most 1'],
      context_window:      [POSITIVE_INTEGER, 'a positive whole number of tokens'],
      max_tool_rounds:     [POSITIVE_INTEGER, 'a positive whole number'],
      doom_loop_threshold: [POSITIVE_INTEGER, 'a positive whole number'],
      token_budget:        [POSITIVE_INTEGER, 'a positive whole number of tokens'],
      cost_budget:         [POSITIVE_NUMBER,  'a positive amount in US dollars']
    }.freeze

    module_function

    # The robot: values that are set, with symbol keys. A config without a
    # robot section (or a test double) has none.
    #
    # @param config [AIA::Config, #robot]
    # @return [Hash{Symbol => Object}]
    def values(config)
      section = config.respond_to?(:robot) ? config.robot : nil
      return {} unless section.respond_to?(:to_h)

      section.to_h.transform_keys(&:to_sym).slice(*KEYS).compact
    end

    # The RunConfig fields for +config+'s robot: section: only the keys that
    # are set, with compact_threshold only when auto_compact is on.
    #
    # @param config [AIA::Config]
    # @return [Hash{Symbol => Object}]
    # @raise [AIA::ConfigurationError] when a value is invalid
    def run_config_params(config)
      settings = values(config)
      validate!(settings)

      settings.slice(*PASSTHROUGH).merge(compaction_params(settings))
    end

    # The auto_compact and compact_threshold fields. With a context_window
    # override auto_compact is a Proc that measures against it; otherwise it
    # is robot_lab's own :context_window strategy.
    #
    # @param settings [Hash] from #values
    # @return [Hash]
    def compaction_params(settings)
      return {} unless compact_mode(settings[:auto_compact]) == :context_window

      threshold = settings.fetch(:compact_threshold, DEFAULT_THRESHOLD)
      window    = settings[:context_window]
      strategy  = window ? AutoCompactor.for_window(window, threshold) : :context_window
      { auto_compact: strategy, compact_threshold: threshold }
    end

    # @param value [String, Symbol, nil] an auto_compact setting
    # @return [Symbol, nil] :none or :context_window; nil when not a known mode
    def compact_mode(value)
      word = value.to_s.strip.downcase
      return :none if word.empty?

      COMPACT_MODES.find { it.to_s == word }
    end

    # @param settings [Hash] from #values
    # @raise [AIA::ConfigurationError] naming every invalid value
    def validate!(settings)
      problems = settings.filter_map { |key, value| problem(key, value) }
      raise ConfigurationError, problems.join('; ') unless problems.empty?
    end

    # What is wrong with one value, or nil when it is fine (or unset).
    #
    # @param key [Symbol] a KEYS member
    # @param value [Object]
    # @return [String, nil]
    def problem(key, value)
      return nil if value.nil?
      return compact_problem(value) if key == :auto_compact

      check, wanted = RULES[key]
      return nil if check.nil? || check.call(value)

      "robot.#{key} must be #{wanted}, got #{value.inspect}"
    end

    def compact_problem(value)
      return nil if compact_mode(value)

      "robot.auto_compact must be #{COMPACT_MODES.join(' or ')}, got #{value.inspect}"
    end

    # The note shown when a robot: key changes mid-session. robot_lab offers
    # no public way to change these on a running robot.
    #
    # @param key [String] the key as typed, e.g. "max_tool_rounds"
    # @return [String]
    def rebuild_note(key)
      "Note: robot.#{key} applies to robots built from now on (recruits, /spawn, special modes, /model); " \
        'robots already in the conversation keep their current setting.'
    end
  end
end
