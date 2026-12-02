# frozen_string_literal: true

# lib/aia/learning_recorder.rb
#
# A robot_lab hook on the :learn family. When a robot stores a new learning
# (Robot#learn with ctx.stored true), the recorder adds it to the session's
# LearningStore, if there is one to write to (see Learnings.writable_store).
#
# Learnings loaded into a robot from the store, or carried over to a rebuilt
# robot, are taught inside .quietly and are not written back. Each write's
# outcome (a LearningStore::Change, or the error that stopped it) is kept
# for /learn to report; .drain hands them over.

require_relative 'hook_installer'
require_relative 'learnings'

module AIA
  class LearningRecorder < RobotLab::Hook
    extend HookInstaller

    QUIET = :aia_learning_recorder_quiet

    @results = []
    @mutex   = Mutex.new

    class << self
      # robot_lab hook: a robot was taught +ctx.text+.
      #
      # @param ctx [RobotLab::LearnHookContext]
      def on_learn(ctx)
        return unless ctx.stored && !quiet?

        store = Learnings.writable_store
        keep(write(store, ctx.text)) if store
        nil
      end

      # Run the block without writing the learnings it teaches.
      def quietly
        thread   = Thread.current
        previous = thread[QUIET]
        thread[QUIET] = true
        yield
      ensure
        thread[QUIET] = previous
      end

      def quiet?
        Thread.current[QUIET] == true
      end

      # The write outcomes since the last drain, oldest first; forgets them.
      #
      # @return [Array<LearningStore::Change, StandardError>]
      def drain
        @mutex.synchronize { @results.slice!(0..) }
      end

      private

      def write(store, text)
        store.add(text)
      rescue SystemCallError, IOError => e
        e
      end

      def keep(result)
        @mutex.synchronize { @results << result }
      end
    end
  end
end
