# frozen_string_literal: true

# lib/aia/session_recorder.rb
#
# The active saved session of a chat: which name and file it writes, and
# how to turn the running robots into a session document. ChatLoop calls
# #save after every turn and directive; nothing is written unless a session
# is active (--session, --resume or /new), so a plain chat behaves exactly as
# before.
#
# A save that fails warns once on stderr and returns false; it never ends
# the chat.

require 'time'
require_relative 'session_store'
require_relative 'session_serializer'
require_relative 'session_restorer'
require_relative 'session_checkpoints'
require_relative 'learnings'
require_relative 'history_transfer'
require_relative 'version'

module AIA
  # :reek:TooManyInstanceVariables -- the session (name, store, stamp, created_at), its collaborators
  #   (checkpoints, warn_io), save state (warned, last save) and the saved entries resume could not restore
  class SessionRecorder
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
      # @raise [AIA::SessionError] when the saved file cannot be read
      def activate(config, client:, presenter:)
        name = config.respond_to?(:session_name) ? config.session_name : nil
        return nil if name.to_s.empty?

        recorder, data = prepare(name, SessionStore.new(dir: SessionStore.dir_for(config)))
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

    attr_reader :name, :store, :last_saved_at

    # @param name [String] a valid session name
    # @param store [AIA::SessionStore]
    # @param stamp [Array, nil] the file's stamp when it was read; nil for a new session
    # @param created_at [Time]
    # @param checkpoints [#call] returns the live ContextDirectives (or nil)
    # @param warn_io [IO] where a failed save is reported
    def initialize(name:, store:, stamp: nil, created_at: Time.now,
                   checkpoints: -> { ContextDirectives.instance }, warn_io: $stderr)
      @name        = SessionStore.validate_name!(name)
      @store       = store
      @stamp       = stamp
      @created_at  = created_at
      @checkpoints = checkpoints
      @warn_io     = warn_io
      @warned      = false
      @kept        = {}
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
    def resume(runnable, data)
      result = SessionRestorer.restore(runnable, data)
      @kept  = result.kept
      SessionRestorer.restore_checkpoints(@checkpoints.call, data, runnable)
      ["Resumed session '#{@name}': #{result.restored} message(s) restored (#{path})", *result.notes].join("\n")
    end

    # Write the session. Returns false (after one warning) when it fails.
    #
    # @param runnable [RobotLab::Robot, RobotLab::Network]
    # @return [Boolean]
    def save(runnable)
      now    = Time.now
      @stamp = @store.save(@name, snapshot(runnable, now), expected: @stamp)
      @last_saved_at = now
      @warned        = false
      true
    rescue StandardError => e
      warn_failure(e)
      false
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
        'updated_at'     => now.iso8601,
        'chief'          => HistoryTransfer.chief_of(runnable)&.name.to_s,
        'robots'         => robot_entries(runnable)
      }.merge(checkpoint_fields)
    end

    private

    # The live robots' entries, after the saved entries of robots that could
    # not be restored on resume (a live robot of the same name wins).
    def robot_entries(runnable)
      roster = SessionRestorer.roster_names(runnable)
      stored = Learnings.stored
      live   = SessionRestorer.robots_of(runnable).to_h do |robot_name, robot|
        [robot_name, SessionSerializer.robot_entry(robot, recruit: !roster.include?(robot_name), stored: stored)]
      end
      @kept.merge(live)
    end

    def checkpoint_fields
      directives = @checkpoints.call
      return { 'checkpoints' => {}, 'checkpoint_counter' => 0, 'last_checkpoint' => nil } unless directives

      {
        'checkpoints'        => SessionCheckpoints.to_h(directives.checkpoint_store),
        'checkpoint_counter' => directives.checkpoint_counter.to_i,
        'last_checkpoint'    => directives.last_checkpoint_name
      }
    end

    def warn_failure(error)
      return if @warned

      @warned = true
      @warn_io.puts "Warning: could not save session '#{@name}': #{error.message}"
    end
  end
end
