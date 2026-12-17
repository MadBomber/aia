# frozen_string_literal: true

# lib/aia/compaction_notice.rb
#
# A robot_lab hook that notices when a robot's conversation was compacted
# automatically (robot.auto_compact), so the user is not surprised later by
# context the model no longer has. robot_lab fires after_compaction before
# the robot's LLM call whenever its compaction strategy runs; the notice is
# kept only when the message count actually changed, and the chat loop shows
# it once the turn is over, next to the GuardMonitor notices. /compact does
# not go through these hooks: it reports its own result.

module AIA
  class CompactionNotice < RobotLab::Hook
    extend HookInstaller

    @notices = []
    @mutex   = Mutex.new

    class << self
      # robot_lab hook: +ctx.robot+'s compaction strategy has run.
      #
      # @param ctx [RobotLab::CompactionHookContext]
      def after_compaction(ctx)
        line = notice(ctx.robot, ctx.messages_before, ctx.compacted_messages)
        @mutex.synchronize { @notices << line } if line
        nil
      end

      # The one-line notice, or nil unless the message count dropped. With
      # robot.context_window set the strategy is a Proc, which robot_lab runs
      # (and wraps in these hooks) on every turn, compacting or not.
      #
      # @param robot [RobotLab::Robot, nil]
      # @param before [Array<#content>]
      # @param after [Array<#content>, nil] nil when the strategy left no result
      # @return [String, nil]
      def notice(robot, before, after)
        return nil if after.nil? || after.size >= before.size

        name = robot.respond_to?(:name) ? robot.name : 'A robot'
        "#{name}: conversation compacted automatically to fit the context window " \
          "(#{ContextUsage.shrinkage(before, after)}). " \
          'Older, less relevant turns are gone.'
      end

      # The notices recorded since the last drain, oldest first; forgets them.
      #
      # @return [Array<String>]
      def drain
        @mutex.synchronize { @notices.slice!(0..) }
      end
    end
  end
end
