# frozen_string_literal: true

# lib/aia/auto_compactor.rb
#
# robot_lab's :context_window auto-compaction compares the conversation with
# the model's context window as the RubyLLM model registry reports it, and
# assumes 200,000 tokens when the registry doesn't know the model. A local
# model loaded with a small window (LM Studio, Ollama) therefore never
# triggers it. When robot.context_window is set, aia hands robot_lab a
# compaction Proc built here instead: the same estimate robot_lab uses (total
# message characters / 4, see ContextUsage), measured against the
# configured window.

require_relative 'context_usage'

module AIA
  module AutoCompactor
    module_function

    # A RunConfig auto_compact Proc for a fixed context window.
    #
    # @param window [Integer] the context window in tokens
    # @param threshold [Float] fraction of the window that triggers compaction
    # @return [Proc] called by robot_lab with the robot before each run
    def for_window(window, threshold)
      ->(robot) { compact(robot, window, threshold) }
    end

    # Compress +robot+'s history when it has reached +threshold+ of +window+.
    # Without the optional classifier gem compaction is skipped with a
    # logged warning, as robot_lab does for its own strategy.
    #
    # @param robot [RobotLab::Robot]
    # @return [Boolean] true when the history was compressed
    def compact(robot, window, threshold)
      return false unless over_threshold?(robot.messages, window, threshold)

      robot.compress_history
      true
    rescue RobotLab::DependencyError => e
      LoggerManager.aia_logger.warn("auto_compact skipped for #{robot.name}: #{e.message}")
      false
    end

    # @param messages [Array<#content>]
    # @return [Boolean]
    def over_threshold?(messages, window, threshold)
      estimated_tokens(messages) >= window * threshold
    end

    # robot_lab's token estimate (see ContextUsage.estimated_tokens).
    #
    # @param messages [Array<#content>]
    # @return [Integer]
    def estimated_tokens(messages)
      ContextUsage.estimated_tokens(messages)
    end
  end
end
