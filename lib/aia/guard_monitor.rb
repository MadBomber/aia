# frozen_string_literal: true

# lib/aia/guard_monitor.rb
#
# A robot_lab hook that notices when a robot guard stops a robot (tool-call
# limit, token or cost budget; see RobotGuard), wherever the robot runs: the
# chief, an @mention, a recruit, or a robot inside a special-mode network,
# where robot_lab shields the exception into an "Error: ..." reply. on_error
# fires before that shield, with the robot at hand, so the monitor repairs
# the robot there (RobotGuard.recover!) and keeps a notice for the chat loop
# to show once the turn is over.
#
# Call sites that rescue a guard error themselves pass it to .handled?, which
# records it the same way; an error already seen by the hook is not
# recorded twice, and a robot stopped the same way again before the notices
# are shown (a /debate runs each robot once per round) gets one notice.
#
# .stops counts every guard stop and is never reset, so a caller can tell
# whether a guard stopped a robot while it ran: compare .stops before and
# after. Special modes use that to end the turn rather than fall back to a
# plain turn when their own error wraps the guard error.

module AIA
  class GuardMonitor < RobotLab::Hook
    extend HookInstaller

    @notices = []
    @seen    = {}.compare_by_identity
    @noticed = {}
    @stops   = 0
    @mutex   = Mutex.new

    class << self
      # robot_lab hook: a robot run raised +ctx.error+.
      #
      # @param ctx [RobotLab::RunHookContext]
      def on_error(ctx)
        handled?(ctx.error, ctx.respond_to?(:robot) ? ctx.robot : nil)
        nil
      end

      # Record +error+ when it is a guard error.
      #
      # @param error [Exception]
      # @param robot [RobotLab::Robot, nil] the robot the guard stopped
      # @return [Boolean] true for a guard error (recorded now or before)
      def handled?(error, robot = nil)
        return false unless RobotGuard.guard_error?(error)

        @mutex.synchronize { record(error, robot) unless @seen.key?(error) }
        true
      end

      # The answer of the call that pushed +robot+ over its budget (see
      # RobotGuard.completed_result), recording the guard stop. nil for any
      # other error.
      #
      # @return [RobotLab::RobotResult, nil]
      def answer_after(error, robot)
        answer = RobotGuard.completed_result(error, robot)
        handled?(error, robot) if answer
        answer
      end

      # @return [Integer] guard stops recorded since aia started
      def stops
        @mutex.synchronize { @stops }
      end

      # True when a guard stopped a robot after .stops returned +mark+.
      #
      # @param mark [Integer] an earlier value of .stops
      def stopped_since?(mark)
        stops > mark
      end

      # The notices recorded since the last drain, oldest first; forgets them.
      #
      # @return [Array<String>]
      def drain
        @mutex.synchronize do
          @seen.clear
          @noticed.clear
          @notices.slice!(0..)
        end
      end

      private

      # Caller holds @mutex. The robot is repaired every time; the notice is
      # kept once per robot and kind of stop.
      def record(error, robot)
        @seen[error] = true
        @stops += 1
        recovery = RobotGuard.recover!(error, robot)
        key = [robot.respond_to?(:name) ? robot.name : nil, RobotGuard.kind(error)]
        return if @noticed.key?(key)

        @noticed[key] = true
        @notices << RobotGuard.notice(error, robot, recovery: recovery)
      end
    end
  end
end
