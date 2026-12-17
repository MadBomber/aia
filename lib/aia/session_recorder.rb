# frozen_string_literal: true

# lib/aia/session_recorder.rb
#
# The active saved session of a chat: which name and file it writes, and
# how to turn the running robots into a session document. ChatLoop calls
# #save after every turn and directive; nothing is written unless a session
# is active (--session, --resume or /new), so a plain chat behaves exactly as
# before.
#
# A save that fails warns on stderr and returns false; it never ends the
# chat. The warning comes again every WARN_EVERY failed saves, and /session
# shows that the session is not being saved. When the file changed on disk
# (another aia, an editor) every later save fails too; the warning names
# /session save NAME, which keeps the current conversation under a new name.

require 'time'
require_relative 'session_store'
require_relative 'session_serializer'
require_relative 'session_restorer'
require_relative 'session_checkpoints'
require_relative 'session_kept'
require_relative 'learnings'
require_relative 'document_index'
require_relative 'narration'
require_relative 'version'

module AIA
  # :reek:TooManyInstanceVariables -- the session (name, store, stamp, created_at), its collaborators
  #   (checkpoints, warn_io), save state (failure, last save) and the saved robots resume could not restore
  class SessionRecorder
    # A failed save is reported again after this many more failures.
    WARN_EVERY = 5

    # Saves that failed in a row, and the last error.
    Failure = Data.define(:count, :error)

    class << self
      # The session the running chat saves to, or nil.
      attr_accessor :current

      # Start the session named by --session/--resume, if any: restore a
      # saved conversation onto +client+ (or note that a new one starts) and
      # make it current.
      #
      # @param config [AIA::Config]
      # @param client [RobotLab::Robot, RobotLab::Network]
      # @param presenter [#display_info]
      # @return [AIA::SessionRecorder, nil]
      # @raise [AIA::SessionError] when the saved file cannot be read or restored
      def activate(config, client:, presenter:)
        name = config.respond_to?(:session_name) ? config.session_name : nil
        return nil if name.to_s.empty?

        recorder, data = prepare(name, SessionStore.for(config))
        presenter.display_info(recorder.start(client, data))
        self.current = recorder
      end

      # A recorder for session +name+ in +store+, and the saved session
      # when one exists (nil for a new session).
      #
      # @return [Array(AIA::SessionRecorder, Hash or nil)]
      # @raise [AIA::SessionError] when the saved file cannot be read
      def prepare(name, store)
        data    = store.exist?(name) ? store.load(name) : nil
        created = SessionSerializer.parse_time(data&.dig('created_at')) || Time.now
        [new(name: name, store: store, stamp: store.stamp(name), created_at: created), data]
      end
    end

    attr_reader :name, :store, :last_saved_at, :failure, :kept

    # @param name [String] a valid session name
    # @param store [AIA::SessionStore]
    # @param stamp [Array, nil] the file's stamp when it was read; nil for a new session
    # @param created_at [Time]
    # @param checkpoints [#call] returns the live ContextDirectives (or nil)
    # @param warn_io [#puts] where a failed save is reported (stderr, by way of NarrationOutput)
    # @param kept [AIA::SessionKept] saved robots a resume could not restore
    def initialize(name:, store:, stamp: nil, created_at: Time.now,
                   checkpoints: -> { ContextDirectives.instance }, warn_io: NarrationOutput.new, kept: SessionKept::NONE)
      @name        = SessionStore.validate_name!(name)
      @store       = store
      @stamp       = stamp
      @created_at  = created_at
      @checkpoints = checkpoints
      @warn_io     = warn_io
      @kept        = kept
      @failure     = nil
    end

    # @return [String] the session file
    def path
      @store.path_for(@name)
    end

    # Begin recording onto +runnable+: restore +data+ when the session was
    # saved before, otherwise just announce the new session.
    #
    # @param data [Hash, nil] the saved session
    # @return [String] the line(s) to show the user
    def start(runnable, data)
      data ? resume(runnable, data) : "Started session '#{@name}' (#{path})"
    end

    # Restore +data+ onto +runnable+ and describe what happened.
    #
    # @return [String] the resume line, plus one line per note
    # @raise [AIA::SessionError] when the file's content cannot be restored
    def resume(runnable, data)
      restore_into(runnable, data)
    rescue SessionError
      raise
    rescue StandardError => e # content SessionShape does not check (a field of the wrong type, ...)
      raise SessionError, "Session file #{path} could not be restored: #{e.message.lines.first.to_s.strip}"
    end

    # @return [String] the resume line and notes
    def restore_into(runnable, data)
      result  = SessionRestorer.restore(runnable, data)
      numbers = SessionRestorer.restore_checkpoints(@checkpoints.call, data, runnable)
      @kept   = SessionKept.from(data, result.kept.keys, numbers)
      resumed = "Resumed session '#{@name}': #{result.restored} message(s) restored (#{path})"
      [resumed, *version_note(data['aia_version']), *result.notes, *DocumentIndex.resume_note(data)].join("\n")
    end

    # A note when the file was written by a newer aia, whose additions this
    # one may not keep when it saves the session again.
    #
    # @param saved [String, nil] the file's aia_version
    # @return [String, nil]
    def version_note(saved)
      return nil unless saved.is_a?(String) && Gem::Version.correct?(saved)
      return nil unless Gem::Version.new(saved) > Gem::Version.new(AIA::VERSION)

      "Note: this session was saved by aia #{saved}, newer than this aia (#{AIA::VERSION}); " \
        "what that version added to the file may be lost when this one saves it."
    end

    # Write the session. Returns false (after a warning) when it fails.
    #
    # @param runnable [RobotLab::Robot, RobotLab::Network]
    # @return [Boolean]
    def save(runnable)
      write(runnable)
      true
    rescue StandardError => e
      record_failure(e)
      false
    end

    # Write the session, raising on failure.
    #
    # @param runnable [RobotLab::Robot, RobotLab::Network]
    # @raise [StandardError] whatever the store or the snapshot raised
    def write(runnable)
      now    = Time.now
      @stamp = @store.save(@name, snapshot(runnable, now), expected: @stamp)
      @last_saved_at = now
      @failure       = nil
    end

    # A recorder saving the current conversation as the new session
    # +new_name+, written now (it must not exist yet). The saved robots this
    # session kept go with it.
    #
    # @param new_name [String]
    # @param runnable [RobotLab::Robot, RobotLab::Network]
    # @return [AIA::SessionRecorder]
    # @raise [AIA::SessionError, StandardError] when it cannot be written
    def save_as(new_name, runnable)
      copy = self.class.new(name: new_name, store: @store, checkpoints: @checkpoints, warn_io: @warn_io, kept: @kept)
      copy.write(runnable)
      copy
    end

    # Forget the saved robots a resume could not restore (/clear).
    #
    # @return [Array<String>] their names
    def forget_kept
      names = @kept.names
      @kept = SessionKept::NONE
      names
    end

    # The session document for the current state of +runnable+.
    #
    # @param runnable [RobotLab::Robot, RobotLab::Network]
    # @param now [Time]
    # @return [Hash]
    def snapshot(runnable, now = Time.now)
      {
        'schema_version' => SessionStore::SCHEMA_VERSION,
        'name'           => @name,
        'aia_version'    => AIA::VERSION,
        'created_at'     => @created_at.iso8601,
        'updated_at'     => now.iso8601
      }.merge(robot_fields(runnable), DocumentIndex.session_fields)
    end

    private

    # The robots and checkpoints. A kept robot is dropped for good once a
    # live robot of its name appears (its saved state is out of date then).
    def robot_fields(runnable)
      live  = live_entries(runnable)
      @kept = @kept.without(live.keys)
      { 'robots' => @kept.entries.merge(live) }.merge(checkpoint_fields(live))
    end

    # @return [Hash{String => Hash}] the live robots' saved entries
    def live_entries(runnable)
      roster = SessionRestorer.roster_names(runnable)
      stored = Learnings.stored
      SessionRestorer.robots_of(runnable).to_h do |robot_name, robot|
        [robot_name, SessionSerializer.robot_entry(robot, recruit: !roster.include?(robot_name), stored: stored)]
      end
    end

    # @param live [Hash{String => Hash}] the live robots' entries, for prefix slices
    def checkpoint_fields(live)
      directives = @checkpoints.call
      return { 'checkpoints' => {}, 'checkpoint_counter' => 0, 'last_checkpoint' => nil } unless directives

      saved = SessionCheckpoints.to_h(directives.checkpoint_store, live.transform_values { it['messages'] })
      {
        'checkpoints'        => @kept.merge_slices(saved),
        'checkpoint_counter' => directives.checkpoint_counter.to_i,
        'last_checkpoint'    => directives.last_checkpoint_name
      }
    end

    # Count a failed save; warn on the first and every WARN_EVERY-th.
    def record_failure(error)
      count    = (@failure&.count || 0) + 1
      @failure = Failure.new(count: count, error: error.message)
      @warn_io.puts(failure_warning(error, count)) if count == 1 || (count % WARN_EVERY).zero?
    end

    # @return [String]
    def failure_warning(error, count)
      head = count == 1 ? "could not save session '#{@name}'" : "session '#{@name}' is still not saved (#{count} saves failed)"
      hint = error.is_a?(SessionConflictError) ? ' Use /session save NAME to keep this conversation under another name.' : ''
      "Warning: #{head}: #{error.message}.#{hint}"
    end
  end
end
