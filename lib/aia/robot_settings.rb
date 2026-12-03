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

    # key => [check, what the value must be]
    RULES = lambda {
      positive_integer = ->(value) { value.is_a?(Integer) && value.positive? }
      positive_number  = ->(value) { value.is_a?(Numeric) && value.positive? }
      fraction         = ->(value) { positive_number.call(value) && value <= 1 }
      {
        compact_threshold:   [fraction,         'a number greater than 0 and at most 1'],
        context_window:      [positive_integer, 'a positive whole number of tokens'],
        max_tool_rounds:     [positive_integer, 'a positive whole number'],
        doom_loop_threshold: [positive_integer, 'a positive whole number'],
        token_budget:        [positive_integer, 'a positive whole number of tokens'],
        cost_budget:         [positive_number,  'a positive amount in US dollars']
      }.freeze
    }.call

    module_function

    # The robot: values that are set, with symbol keys. A value that means
    # "not set" (nil, false, none, off ...; see #unset_word?) is left out, so
    # auto_compact: off is auto_compact: none and token_budget: none is no
    # budget. A config without a robot section (or a test double) has none.
    #
    # @param config [AIA::Config, #robot]
    # @return [Hash{Symbol => Object}]
    def values(config)
      section = config.respond_to?(:robot) ? config.robot : nil
      return {} unless section.respond_to?(:to_h)

      section.to_h.transform_keys(&:to_sym).slice(*KEYS).reject { |_key, value| value.nil? || unset_word?(value) }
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
    # @return [Symbol, nil] :none (also for off/no/false) or :context_window;
    #   nil when not a known mode
    def compact_mode(value)
      word = value.to_s.strip.downcase
      return :none if word.empty? || unset_word?(value)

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

    # Words that, as a robot: value, mean "not set": /config robot.KEY none
    # removes a limit. YAML reads off/no/false as false, which also counts,
    # and so does an empty string (AIA_ROBOT__TOKEN_BUDGET=).
    UNSET_WORDS = %w[none off no false nil null ~].freeze

    # @param value [Object] a value as typed or read from YAML
    def unset_word?(value)
      return value == false unless value.is_a?(String) || value.is_a?(Symbol)

      word = value.to_s.strip.downcase
      word.empty? || UNSET_WORDS.include?(word)
    end

    # The note shown when robot: keys change mid-session. robot_lab offers
    # no public way to change these on a running robot.
    #
    # @param keys [Array<String, Symbol>] the keys that changed, e.g. :max_tool_rounds
    # @return [String]
    def rebuild_note(*keys)
      names = keys.map { "robot.#{it}" }.join(', ')
      verb  = keys.size == 1 ? 'applies' : 'apply'
      "Note: #{names} #{verb} to robots built from now on (recruits, /spawn, special modes, /model); " \
        'robots already in the conversation keep their current setting.'
    end
  end
end
