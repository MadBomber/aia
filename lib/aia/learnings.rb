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
#
# The store is whatever .store_builder returns (LearningSettings.store_for,
# a LearningStore file, by default), so an extension can supply another
# backend by setting .store_builder once, before the session starts. A store
# needs only what aia calls:
#
#   entries     -> Array<String>  the learnings to load, oldest first
#   add(text)   -> #stored, #dropped, #replaced (LearningStore::Change)
#   remove(text)-> the removed String, or nil
#   location    -> String         where they are kept, for /learnings
#   max         -> Integer        the most kept, for /learn's report
#   unloaded    -> Integer        how many are kept but not loaded
#
# add and remove report a refusal or failure by raising LearningStoreError
# (or SystemCallError / IOError); aia shows it as "not saved: ...".

require_relative 'learning_settings'
require_relative 'narration'

module AIA
  module Learnings
    class << self
      # @return [LearningStore, nil] nil when learnings.enabled is false
      attr_reader :store

      # @return [LearningScope::Resolved, nil]
      attr_reader :scope

      # Builds the session's store: (config, scope) -> store.
      #
      # @return [#call]
      attr_accessor :store_builder

      # The errors a store's add and remove raise when they do not write.
      def write_errors
        [LearningStoreError, SystemCallError, IOError]
      end

      # Set up learnings for this session and, when any were stored, say how
      # many and from which scope.
      #
      # @param config [AIA::Config]
      # @param writable [Boolean] false for one-shot runs: read, never write
      # @param cwd [String] the directory the project scope is taken from
      # @param notify [#call] shows a one-line note; stderr by default
      # @return [Integer] the number of stored learnings loaded
      def start(config, writable:, cwd: Dir.pwd, notify: ->(line) { NarrationOutput.note(line) })
        reset!
        return 0 unless LearningSettings.enabled?(config)

        @scope    = LearningSettings.resolve_scope(config, cwd: cwd)
        @store    = store_builder.call(config, @scope)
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
        @hidden   = []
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
        found = store ? store.entries : []
        @hidden.empty? ? found : found - @hidden
      end

      # Run the block with +texts+ left out of .stored, so robots built
      # inside it (the crew /forget rebuilds) do not get them, though they
      # are still saved.
      def without(texts)
        previous = @hidden
        @hidden  = previous + Array(texts)
        yield
      ensure
        @hidden = previous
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
        note_unloaded(notify)
        count
      end

      # One line when the store keeps more learnings than learnings.max.
      def note_unloaded(notify)
        store  = @store
        extra  = store.unloaded
        return unless extra.positive?

        notify.call("Note: #{store.location} holds #{extra} more than learnings.max (#{store.max}); the oldest #{extra} " \
                    'are not loaded, and the next saved learning removes them (naming each).')
      end
    end

    reset!
    self.store_builder = LearningSettings.method(:store_for)
  end
end
