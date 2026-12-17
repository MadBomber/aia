# lib/aia/directives/session_directives.rb
#
# Saved-session directives: /session shows the active session and
# /session save NAME saves the current conversation under a new name; /new
# starts a fresh conversation saved under a new name. See SessionRecorder.

require_relative '../session_recorder'

module AIA
  class SessionDirectives < Directive
    state_setting! :session, :new

    NO_SESSION = "No session is active; this chat is not being saved. " \
                 "Start one with /session save NAME or /new NAME, or run aia --chat --session NAME.".freeze

    desc "Show the saved session (name, file, messages, checkpoints, last save); " \
         "/session save NAME saves this conversation as a new session"
    def session(args = [], _unused = nil)
      return save_session_as(args[1]) if args.first == 'save'

      recorder = SessionRecorder.current
      return NO_SESSION unless recorder

      session_report(recorder, robot_counts(AIA.client), checkpoint_count)
    end

    desc "Start a fresh conversation saved as a new session (the old session file is kept)"
    def new(args = [], _unused = nil)
      name     = new_session_name(args.first)
      previous = SessionRecorder.current
      store    = previous&.store || configured_store
      return exists_error(name) if store.exist?(name)

      not_restored = kept_names(previous)
      start_new_session(name, store)
      new_session_message(name, store.path_for(name), previous, not_restored)
    rescue SessionError => e
      "Error: #{e.message}"
    end

    # --- helpers (no desc → not registered as directives) ---

    # /session save NAME: keep the current conversation, checkpoints and
    # learnings under a new session name and save there from now on. The
    # session that was active is left as it was last saved.
    def save_session_as(given)
      name     = new_session_name(given)
      previous = SessionRecorder.current
      store    = previous&.store || configured_store
      return exists_error(name) if store.exist?(name)

      recorder = previous ? previous.save_as(name, AIA.client) : fresh_recorder(name, store)
      SessionRecorder.current = recorder
      "Saved this conversation as session '#{name}' (#{recorder.path}); it is saved there from now on."
    rescue StandardError => e
      "Error: could not save session '#{name}': #{e.message}"
    end

    # A new recorder for +name+ that has written the conversation.
    def fresh_recorder(name, store)
      SessionRecorder.new(name: name, store: store).tap { it.write(AIA.client) }
    end

    def exists_error(name)
      "Error: A session named '#{name}' already exists; resume it with aia --chat --session #{name}."
    end

    # The name given, or a timestamp when none was given.
    def new_session_name(given)
      given.to_s.empty? ? default_session_name : given.to_s
    end

    # The store in the configured sessions directory.
    def configured_store
      SessionStore.for(AIA.config)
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

    # The saved robots +recorder+'s resume could not restore.
    #
    # @param recorder [AIA::SessionRecorder, nil]
    # @return [Array<String>]
    def kept_names(recorder)
      recorder ? recorder.kept.names : []
    end

    # @param previous [AIA::SessionRecorder, nil] the session that was active
    # @param not_restored [Array<String>] its saved robots a resume could not
    #   restore: they stay in its file, not in the new session
    def new_session_message(name, path, previous, not_restored = [])
      kept = previous ? " Session '#{previous.name}' is kept." : ""
      unless not_restored.empty?
        kept += " Its saved robots that were not restored (#{not_restored.join(', ')}) stay there, not in '#{name}'."
      end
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
      lines.concat(kept_lines(recorder.kept))
      lines << "Checkpoints: #{checkpoints}"
      lines << "Last saved: #{saved}"
      lines.concat(failure_lines(recorder.failure))
      lines.join("\n")
    end

    # @param kept [AIA::SessionKept]
    # @return [Array<String>]
    def kept_lines(kept)
      kept.empty? ? [] : ["Not restored (kept in the file as saved): #{kept.names.join(', ')}"]
    end

    # Lines saying the session is not being saved, when it is not.
    #
    # @param failure [AIA::SessionRecorder::Failure, nil]
    # @return [Array<String>]
    def failure_lines(failure)
      return [] unless failure

      ["NOT SAVED: the last #{failure.count} save(s) failed (#{failure.error}).",
       "Use /session save NAME to keep this conversation under another name."]
    end

    private

    # Clear every robot's conversation and checkpoints (as /clear does),
    # then save under +name+ from now on. The first save happens after the
    # directive, as for every directive (ChatLoop#process_input).
    def start_new_session(name, store)
      ContextDirectives.instance&.clear([], nil)
      SessionRecorder.current = SessionRecorder.new(name: name, store: store)
    end
  end
end
