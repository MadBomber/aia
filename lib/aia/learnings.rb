# frozen_string_literal: true

# lib/aia/learnings.rb
#
# The session's learnings setup. robot_lab keeps a robot's learnings
# (Robot#learn) only for the life of that robot object and prepends them to
# every user message it sends. With learnings.enabled, aia keeps them in a
# LearningStore file and loads them into each robot that takes part in the
# conversation (see LearningReplay); LearningRecorder writes new ones to the
# file.
#
# .start runs once per session, after the config is checked. In a one-shot
# run the store is read but never written. With learnings.enabled false
# there is no store at all: nothing is read, written or printed.

require_relative 'learning_settings'

module AIA
  module Learnings
    class << self
      # @return [LearningStore, nil] nil when learnings.enabled is false
      attr_reader :store

      # @return [LearningScope::Resolved, nil]
      attr_reader :scope

      # Set up learnings for this session and, when any were stored, say how
      # many and from which scope.
      #
      # @param config [AIA::Config]
      # @param writable [Boolean] false for one-shot runs: read, never write
      # @param cwd [String] the directory the project scope is taken from
      # @param notify [#call] shows a one-line note; stderr by default
      # @return [Integer] the number of stored learnings loaded
      def start(config, writable:, cwd: Dir.pwd, notify: ->(line) { $stderr.puts(line) })
        reset!
        return 0 unless LearningSettings.enabled?(config)

        @scope    = LearningSettings.resolve_scope(config, cwd: cwd)
        @store    = LearningSettings.store_for(config, @scope)
        @writable = writable
        LearningRecorder.install!
        announce(notify)
      end

      # Forget the session's setup (and the one-time note).
      def reset!
        @store    = nil
        @scope    = nil
        @writable = false
        @noted    = false
      end

      # The store new learnings are written to: none in a one-shot run or
      # with learnings disabled.
      #
      # @return [LearningStore, nil]
      def writable_store
        @writable ? @store : nil
      end

      # The stored learnings to load into a robot ([] when disabled).
      #
      # @return [Array<String>]
      def stored
        @store ? @store.entries : []
      end

      # LearningSettings::DISABLED_NOTE the first time a learning is not
      # saved because learnings are disabled; nil when they are enabled and
      # after the first time.
      #
      # @return [String, nil]
      def unsaved_note
        return nil if @store || @noted

        @noted = true
        LearningSettings::DISABLED_NOTE
      end

      private

      def announce(notify)
        notify.call(@scope.note) if @scope.note
        count = stored.size
        notify.call("Loaded #{count} #{count == 1 ? 'learning' : 'learnings'} (scope: #{@scope.label})") if count.positive?
        count
      end
    end

    reset!
  end
end
