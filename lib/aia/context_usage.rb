# frozen_string_literal: true

# lib/aia/context_usage.rb
#
# How much of a model's context window a conversation fills. The token
# estimate is robot_lab's own (Robot#over_compact_threshold?): total message
# content characters / 4. The window is robot.context_window when it is set
# (a local model loaded with a small window), otherwise the RubyLLM model
# registry's value, otherwise unknown.

module AIA
  module ContextUsage
    CHARS_PER_TOKEN = 4

    module_function

    # robot_lab's token estimate: total content characters / 4.
    #
    # @param messages [Array<#content>]
    # @return [Integer]
    def estimated_tokens(messages)
      Array(messages).sum { it.content.to_s.length } / CHARS_PER_TOKEN
    end

    # The context window, in tokens, of +model_id+: the robot.context_window
    # override in +config+ when set, else the model registry's value.
    #
    # @param model_id [String, nil]
    # @param config [AIA::Config, nil]
    # @return [Integer, nil] nil when neither knows
    def window(model_id, config = nil)
      positive_tokens(RobotSettings.values(config)[:context_window]) || positive_tokens(registry_window(model_id))
    end

    # +value+ as a positive Integer, or nil (a String such as "8192" is
    # converted; anything else is unknown).
    def positive_tokens(value)
      number = Integer(value, exception: false) if value.is_a?(Numeric) || value.is_a?(String)
      number&.positive? ? number : nil
    end

    # @param model_id [String, nil]
    # @return [Integer, nil]
    def registry_window(model_id)
      return nil if model_id.to_s.empty?

      RubyLLM.models.find(model_id)&.context_window
    rescue StandardError
      nil
    end

    # The context-use line for +robot+: estimated tokens in its conversation
    # and the share of its model's window they fill.
    #
    # @param robot [RobotLab::Robot]
    # @param config [AIA::Config, nil]
    # @return [String]
    def of(robot, config = nil)
      describe(estimated_tokens(robot.messages), window(robot.model, config))
    end

    # "~12,345 tokens (6% of a 200,000-token window)", or just the tokens
    # when the window is unknown.
    #
    # @param tokens [Integer]
    # @param window [Integer, nil]
    # @return [String]
    def describe(tokens, window)
      text   = "#{approximate(tokens)} tokens"
      window = positive_tokens(window)
      return "#{text} (context window unknown)" unless window

      "#{text} (#{percent(tokens, window)}% of a #{RobotGuard.group_digits(window)}-token window)"
    end

    # "24 → 11 messages, ~8,300 → ~2,950 tokens"
    #
    # @param before [Array<#content>]
    # @param after [Array<#content>]
    # @return [String]
    def shrinkage(before, after)
      "#{before.size} → #{after.size} messages, " \
        "#{approximate(estimated_tokens(before))} → #{approximate(estimated_tokens(after))} tokens"
    end

    # 12345 -> "~12,345"
    def approximate(tokens)
      "~#{RobotGuard.group_digits(tokens)}"
    end

    # @return [Integer] tokens as a whole percentage of window
    def percent(tokens, window)
      (tokens * 100.0 / window).round
    end
  end
end
