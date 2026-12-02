# lib/aia/directives/session_directives.rb
#
# Saved-session directives: /session shows the active session, /new starts
# a fresh conversation saved under a new name. See SessionRecorder.

require_relative '../session_recorder'

module AIA
  class SessionDirectives < Directive
    state_setting! :session, :new

    NO_SESSION = "No session is active; this chat is not being saved. " \
                 "Start one with /new NAME, or run aia --chat --session NAME.".freeze

    desc "Show the saved session: name, file, message counts, checkpoints, last save"
    def session(_args = [], _unused = nil)
      recorder = SessionRecorder.current
      return NO_SESSION unless recorder

      session_report(recorder, robot_counts(AIA.client), checkpoint_count)
    end

    desc "Start a fresh conversation saved as a new session (the old session file is kept)"
    def new(args = [], _unused = nil)
      name     = new_session_name(args.first)
      previous = SessionRecorder.current
      store    = previous&.store || configured_store
      return "Error: A session named '#{name}' already exists; resume it with aia --chat --session #{name}." if store.exist?(name)

      start_new_session(name, store)
      new_session_message(name, store.path_for(name), previous)
    rescue SessionError => e
      "Error: #{e.message}"
    end

    # --- helpers (no desc → not registered as directives) ---

    # The name given to /new, or a timestamp when none was given.
    def new_session_name(given)
      given.to_s.empty? ? default_session_name : given.to_s
    end

    # The store in the configured sessions directory.
    def configured_store
      SessionStore.new(dir: SessionStore.dir_for(AIA.config))
    end

    # A name for /new without one: the local time, to the second.
    def default_session_name(now = Time.now)
      now.strftime('%Y%m%d-%H%M%S')
    end

    # @return [Hash{String => Integer}] non-system message count per robot
    def robot_counts(client)
      return {} unless client

      SessionRestorer.robots_of(client).transform_values do |robot|
        Array(robot.messages).count { it.role != :system }
      end
    end

    # @param previous [AIA::SessionRecorder, nil] the session that was active
    def new_session_message(name, path, previous)
      kept = previous ? " Session '#{previous.name}' is kept." : ""
      "Started new session '#{name}' (#{path}).#{kept}"
    end

    def checkpoint_count
      ContextDirectives.instance&.checkpoint_store&.size.to_i
    end

    # :reek:FeatureEnvy -- formats the recorder's fields for display
    def session_report(recorder, counts, checkpoints)
      saved = recorder.last_saved_at&.strftime('%Y-%m-%d %H:%M:%S') || 'not yet'
      lines = ["Session: #{recorder.name}", "File: #{recorder.path}", "Messages:"]
      lines.concat(counts.map { |robot, count| "  #{robot}: #{count}" })
      lines << "Checkpoints: #{checkpoints}"
      lines << "Last saved: #{saved}"
      lines.join("\n")
    end

    private

    # Clear every robot's conversation and checkpoints (as /clear does),
    # then save under +name+ from now on.
    def start_new_session(name, store)
      ContextDirectives.instance&.clear([], nil)
      recorder = SessionRecorder.new(name: name, store: store)
      SessionRecorder.current = recorder
      client = AIA.client
      recorder.save(client) if client
    end
  end
end
