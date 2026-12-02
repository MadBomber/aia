# frozen_string_literal: true

# lib/aia/turn_recorder.rb
#
# A robot_lab hook that reports what every robot run used to the session
# tracker (SessionTracker#record_run), wherever the robot runs: the chief, an
# @mention, a recruit the chief asked through a tool, a /spawn specialist,
# the robots of /debate, /delegate, /decompose and /orchestrate, probes,
# the /compact summarizer, a /model history replay. Before, only the runs a
# call site recorded itself were counted, so most of those cost nothing in
# /cost. The runs count toward the token and cost totals, not the turn
# counter; the chat loop and the handlers still count the user's turns, and
# the tracker keeps a run they record from being counted twice. Each run is
# labelled with RunPurpose.current (compaction, a special mode, ...).
#
# after_run fires only for a run that returned. A run that a budget stopped
# after its call completed raises instead; on_error records the answer that
# call paid for (RobotGuard.completed_result). A run stopped any other way
# reported no usage and is not recorded.
#
# A hook that raises fails the robot's run, so every failure here is logged
# and swallowed.

require_relative 'run_purpose'

module AIA
  class TurnRecorder < RobotLab::Hook
    extend HookInstaller

    @tracker = nil

    class << self
      # The tracker runs are reported to; AIA.session_tracker unless set.
      attr_writer :tracker

      # @return [AIA::SessionTracker, nil]
      def tracker
        @tracker || AIA.session_tracker
      end

      # robot_lab hook: a robot run is starting.
      #
      # @param ctx [RobotLab::RunHookContext]
      def before_run(ctx)
        ctx.local.started_at = now
        nil
      end

      # robot_lab hook: a robot run returned +ctx.response+.
      #
      # @param ctx [RobotLab::RunHookContext]
      def after_run(ctx)
        record(ctx.robot, ctx.response, elapsed(ctx))
      end

      # robot_lab hook: a robot run raised +ctx.error+. on_error also fires
      # for network and task errors; only a robot run's error is looked at.
      #
      # @param ctx [RobotLab::HookContext]
      def on_error(ctx)
        return nil unless ctx.is_a?(RobotLab::RunHookContext)

        robot = ctx.robot
        record(robot, RobotGuard.completed_result(ctx.error, robot), elapsed(ctx))
      end

      # Report +result+, the result of a run of +robot+, to the tracker.
      # Nothing happens without a result or a tracker.
      #
      # @param robot [RobotLab::Robot, nil]
      # @param result [RobotLab::RobotResult, nil]
      # @param elapsed [Float, nil]
      def record(robot, result, elapsed = nil)
        target = tracker
        return nil unless result && target

        target.record_run(model: robot_attr(robot, :model), robot: robot_attr(robot, :name),
                          result: result, elapsed: elapsed, purpose: RunPurpose.current)
        nil
      rescue StandardError => e
        LoggerManager.aia_logger.warn("Turn recording failed: #{e.class}: #{e.message}")
        nil
      end

      private

      def now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end

      # Seconds since before_run, or nil when it did not run.
      def elapsed(ctx)
        started = ctx.local.started_at
        started && (now - started)
      end

      def robot_attr(robot, name)
        robot.respond_to?(name) ? robot.public_send(name)&.to_s : nil
      end
    end
  end
end
