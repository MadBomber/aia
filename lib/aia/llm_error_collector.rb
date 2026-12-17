# frozen_string_literal: true

# lib/aia/llm_error_collector.rb
#
# A robot_lab hook that remembers the exceptions robots raise while a
# pipeline step runs. robot_lab's Network shields a robot's exception into
# an "Error: ..." reply so one failing robot cannot crash the network, which
# also hides the failure from aia: a batch run would print the error as the
# answer and exit 0. The on_error hook fires before the shield, so the
# PipelineOrchestrator can ask afterwards whether the step really failed.

module AIA
  class LLMErrorCollector < RobotLab::Hook
    extend HookInstaller

    # +detail+ is the error in one line (RobotGuard.describe): a guard error
    # names the limit that stopped the robot and how much was used. +answer+
    # is the answer of a call that completed but pushed the robot over its
    # budget (RobotGuard.completed_result), recovered before robot_lab's
    # Network replaced it with an "Error: ..." reply.
    Entry = Data.define(:robot_name, :error, :detail, :answer) do
      def initialize(robot_name:, error:, detail: nil, answer: nil)
        super
      end

      def guard? = RobotGuard.guard_error?(error)

      def to_s
        prefix = robot_name.empty? ? '' : "#{robot_name}: "
        "#{prefix}#{detail || "#{error.class}: #{error.message}"}"
      end
    end

    @errors = []
    @mutex  = Mutex.new

    class << self
      # robot_lab hook: a robot run raised +ctx.error+.
      #
      # @param ctx [RobotLab::RunHookContext]
      def on_error(ctx)
        robot = ctx.respond_to?(:robot) ? ctx.robot : nil
        error = ctx.error
        name  = robot.respond_to?(:name) ? robot.name.to_s : ''
        entry = Entry.new(robot_name: name, error: error, detail: RobotGuard.describe(error, robot),
                          answer: RobotGuard.completed_result(error, robot))
        @mutex.synchronize { @errors << entry }
      end

      # Forget the errors of the previous step.
      def reset!
        @mutex.synchronize { @errors.clear }
      end

      # @return [Array<Entry>] the errors recorded since the last reset!
      def errors
        @mutex.synchronize { @errors.dup }
      end

      def errors?
        !errors.empty?
      end

      # One line naming the prompt and every distinct error in +entries+.
      #
      # @param prompt_id [String]
      # @param entries [Array<Entry>] defaults to every recorded error
      # @return [String]
      def message(prompt_id, entries = errors)
        "LLM error in prompt '#{prompt_id}': #{entries.map(&:to_s).uniq.join('; ')}"
      end

      # The errors that are not robot guard stops (GuardMonitor reports those).
      #
      # @return [Array<Entry>]
      def unguarded
        errors.reject(&:guard?)
      end

      # The answers of calls that completed but crossed a budget.
      #
      # @return [Array<RobotLab::RobotResult>]
      def answers
        errors.filter_map(&:answer)
      end
    end
  end
end
