# frozen_string_literal: true

# lib/aia/run_purpose.rb
#
# What the robot runs happening now are for, when it is not the
# conversation itself: 'compaction' while /compact asks for summaries,
# 'model_summary' or 'model_replay' while /model carries the conversation
# over, a special mode's name ('debate', 'delegate', ...) while it runs, and
# 'probe' for a planning probe. TurnRecorder labels each run it reports
# with it, so /cost can say what the spend was for.
#
# The label is process-wide, not per thread: a special mode's robots run in
# threads of their own, and chat handles one input at a time.

module AIA
  module RunPurpose
    LOCK = Mutex.new
    @current = nil

    class << self
      # The label of the runs happening now, or nil for the conversation.
      #
      # @return [String, nil]
      def current
        LOCK.synchronize { @current }
      end

      # Run the block with +label+ as the current purpose; the previous one
      # comes back afterwards.
      #
      # @param label [String, Symbol]
      # @return the block's value
      def during(label)
        previous = swap(label.to_s)
        begin
          yield
        ensure
          swap(previous)
        end
      end

      private

      def swap(label)
        LOCK.synchronize do
          previous = @current
          @current = label
          previous
        end
      end
    end
  end
end
