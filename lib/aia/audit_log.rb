# frozen_string_literal: true

# lib/aia/audit_log.rb
#
# audit.db: PATH (--audit-db PATH, AIA_AUDIT__DB) turns on robot_lab-audit:
# a SQLite file with one row per robot run and per tool call, for every
# robot aia builds (the chief, recruits, /spawn specialists, the robots of
# the special modes, the /compact summarizer). Each row has the input and
# output as JSON, any error, and the timing. Rows written inside a network
# run (the special modes) carry that run's run_id and the network_runs table
# has the run itself; an ordinary chat turn runs the chief on its own, so
# its rows have no run_id.
#
# The gem's hook is registered once per process, on robot_lab's global
# registry, before any robot is built, so every rebuild (/model, /config,
# /forget) keeps it. The file holds prompts and tool output: aia creates it
# 0600 (and its directory 0700) when it does not exist; an existing file
# keeps its permissions.
#
# With audit.db set and the gem missing, aia says so in one line and goes
# on without the log.

require_relative 'private_file'
require_relative 'extensions'
require_relative 'extension_settings'
require_relative 'hook_installer'

module AIA
  module AuditLog
    OUTCOME = 'Continuing without the audit log.'

    class << self
      # @return [String, nil] the database in use, once enabled
      attr_reader :path

      # Turn the audit log on when +config+ names a database and the gem
      # loads. Does nothing the second time.
      #
      # @param config [AIA::Config]
      # @param registry [RobotLab::HookRegistry] where the hook is registered
      # @param enabler [#call, nil] (path, registry) -> turns the gem on;
      #   defaults to RobotLab::Audit's own entry point
      # @return [String, nil] the database path, or nil when not enabled
      def enable(config, registry: RobotLab.hooks, enabler: nil)
        return @path if @path

        db = ExtensionSettings.audit_db(config)
        return nil unless db && Extensions.require!(:audit, setting: 'audit.db', outcome: OUTCOME)

        prepare(db)
        (enabler || method(:enable_gem)).call(db, registry)
        Extensions.activate(:audit)
        @path = db
      end

      # Forget that the log was enabled (tests).
      def reset!
        @path = nil
      end

      # Create the file 0600 in a directory created 0700. A directory or
      # file that exists already keeps its mode: the path is the user's.
      #
      # @param db [String]
      def prepare(db)
        PrivateFile.prepare_dir(File.dirname(db), enforce: false)
        File.open(db, 'a', PrivateFile::FILE_MODE, &:close)
      end

      # RobotLab::Audit.enable registers its hook with RobotLab.on, every
      # time it is called. When the hook is on +registry+ already only the
      # database is set.
      #
      # @param db [String]
      # @param registry [RobotLab::HookRegistry]
      def enable_gem(db, registry)
        hook = RobotLab::Audit::Hook
        return RobotLab::Audit.enable(db_path: db) unless HookInstaller.registered?(hook, registry)

        hook.event_log = RobotLab::Audit::EventLog.new(db_path: db)
      end
    end
  end
end
