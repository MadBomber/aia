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
# recorded twice.

module AIA
  class GuardMonitor < RobotLab::Hook
    extend HookInstaller

    @notices = []
    @seen    = {}.compare_by_identity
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

      # The notices recorded since the last drain, oldest first; forgets them.
      #
      # @return [Array<String>]
      def drain
        @mutex.synchronize do
          @seen.clear
          @notices.slice!(0..)
        end
      end

      private

      # Caller holds @mutex.
      def record(error, robot)
        @seen[error] = true
        cleared = !RobotGuard.recover!(error, robot).nil?
        @notices << RobotGuard.notice(error, robot, cleared: cleared)
      end
    end
  end
end
