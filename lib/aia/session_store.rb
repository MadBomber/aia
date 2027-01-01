# frozen_string_literal: true

# lib/aia/session_store.rb
#
# Plain file store for saved chat sessions: one JSON file per session,
# <dir>/<name>.json. The directory is injected so the store can be tested
# against a tmpdir; SessionStore.dir_for(config) gives the configured one
# (sessions.dir, else <paths.aia_dir>/sessions).
#
# Files are written with PrivateFile: under an exclusive lock (NAME.json.lock),
# through an fsynced temp file renamed over the old one, mode 0600. aia's own
# directory (<paths.aia_dir>/sessions) is created 0700 and loses any group or
# other access on each save; a directory named with sessions.dir is created
# 0700 when missing and otherwise left as it is.
#
# A file that is not valid JSON, has the wrong structure (SessionShape), or
# carries a schema_version this aia does not know raises AIA::SessionError
# with a one-line message and is never overwritten.

require 'json'
require 'time'
require_relative 'errors'
require_relative 'private_file'
require_relative 'session_shape'

module AIA
  # Raised for session file problems: a bad name, an unreadable file, or a
  # file that changed on disk since aia last read or wrote it.
  class SessionError < Error; end

  # The session file changed on disk since aia last read or wrote it
  # (another aia, or an editor); aia will not overwrite it.
  class SessionConflictError < SessionError; end

  # :reek:TooManyMethods -- the store's file operations plus the small readers behind its summaries
  #   (updated time, mtime, the note for skipped files) and the parse/shape/schema checks
  class SessionStore
    SCHEMA_VERSION = 1
    EXTENSION      = '.json'
    NAME_PATTERN   = /\A[A-Za-z0-9][A-Za-z0-9._-]{0,63}\z/

    # One saved session, for --list-sessions and --resume. +updated_at+ is a
    # Time: the file's updated_at, or its mtime when that is missing or not a
    # time (and for a file that could not be read). +error+ is set, and the
    # counts are nil, for a file that could not be read.
    Summary = Data.define(:name, :path, :updated_at, :message_count, :models, :aia_version, :error) do
      # @return [Boolean]
      def readable? = error.nil?

      # @return [String, nil] why the file could not be read
      def reason = error
    end

    attr_reader :dir

    # The store in the configured directory; only aia's own directory has
    # its permissions tightened (see PrivateFile.prepare_dir).
    #
    # @param config [AIA::Config]
    # @return [SessionStore]
    def self.for(config)
      new(dir: dir_for(config), own_dir: !custom_dir?(config))
    end

    # Whether sessions.dir names a directory.
    def self.custom_dir?(config)
      sessions = config.respond_to?(:sessions) ? config.sessions : nil
      custom   = sessions.respond_to?(:dir) ? sessions.dir : nil
      !custom.to_s.strip.empty?
    end

    # The configured sessions directory: sessions.dir when set, otherwise
    # <paths.aia_dir>/sessions.
    #
    # @param config [AIA::Config]
    # @return [String] an absolute path
    def self.dir_for(config)
      return File.expand_path(config.sessions.dir.to_s) if custom_dir?(config)

      File.join(File.expand_path(config.paths.aia_dir.to_s), 'sessions')
    end

    # Raise unless +name+ is a usable session name: letters, digits, '.',
    # '_' and '-', starting with a letter or digit, at most 64 characters.
    #
    # @param name [String]
    # @return [String] the name
    # @raise [AIA::SessionError]
    def self.validate_name!(name)
      text = name.to_s
      return text if text.match?(NAME_PATTERN)

      raise SessionError,
            "Invalid session name '#{text}': use letters, digits, '.', '_' or '-' " \
            "(at most 64 characters, starting with a letter or digit)"
    end

    # Total saved messages across robot entries.
    #
    # @param robots [Array<Hash>] the values of a session's 'robots'
    # @return [Integer]
    def self.message_count(robots)
      robots.sum { Array(it['messages']).size }
    end

    # @param dir [String] directory holding the session files
    # @param own_dir [Boolean] aia's own directory: keep it private (0700)
    # :reek:BooleanParameter -- whether the directory is aia's own is a yes/no fact about it
    def initialize(dir:, own_dir: true)
      @dir     = dir
      @own_dir = own_dir
    end

    # @param name [String]
    # @return [String] the session's file path
    def path_for(name)
      File.join(@dir, "#{self.class.validate_name!(name)}#{EXTENSION}")
    end

    # @param name [String]
    # @return [Boolean]
    def exist?(name)
      File.file?(path_for(name))
    end

    # Read and check one session file.
    #
    # @param name [String]
    # @return [Hash] the session data (String keys)
    # @raise [AIA::SessionError] when the file is missing, unreadable, not
    #   JSON, of the wrong structure, or of an unknown schema
    def load(name)
      path = path_for(name)
      raise SessionError, "No saved session named '#{name}' in #{@dir}" unless File.file?(path)

      parse(File.read(path, encoding: 'UTF-8'), path)
    rescue SystemCallError, IOError, EncodingError => e
      raise SessionError, "Cannot read session file #{path}: #{e.message}"
    end

    # Write +data+ as the session +name+, atomically. Unless +expected+ is
    # :any, the file on disk must still have that stamp (from the last load
    # or save; nil means "must not exist yet"). Otherwise nothing is written:
    # another process or an editor changed the file, and overwriting it
    # would lose that change.
    #
    # @param name [String]
    # @param data [Hash]
    # @param expected [Array, nil, :any] the stamp the file should have now
    # @return [Array] the new stamp
    # @raise [AIA::SessionError] (SessionConflictError when the file changed)
    def save(name, data, expected: :any)
      path = path_for(name)
      PrivateFile.prepare_dir(@dir, enforce: @own_dir)
      PrivateFile.locked(path) do
        guard_unchanged!(name, path, expected) unless expected == :any
        PrivateFile.remove_orphans(path)
        PrivateFile.write_atomically(path, JSON.pretty_generate(data))
        stamp(name)
      end
    end

    # A file's identity for change detection: [mtime, size], or nil when absent.
    #
    # @param name [String]
    # @return [Array, nil]
    def stamp(name)
      stat = File.stat(path_for(name))
      [stat.mtime.to_r, stat.size]
    rescue Errno::ENOENT
      nil
    end

    # Every session file in the directory, newest first (by time, then by
    # name). Unreadable files are listed with an error instead of being
    # skipped.
    #
    # @return [Array<Summary>]
    def summaries
      names.map { summary_for(it) }.sort_by { |summary| [-summary.updated_at.to_r, summary.name] }
    end

    # The name of the most recently updated readable session, or nil. Newer
    # files that could not be read are passed to +notify+ in one line, so a
    # resume never silently picks an older session.
    #
    # @param notify [#call]
    # @return [String, nil]
    def most_recent(notify: ->(_line) {})
      all     = summaries
      newest  = all.index(&:readable?)
      skipped = newest ? all.first(newest) : all
      notify.call(skipped_note(skipped)) if skipped.any?
      newest && all[newest].name
    end

    # Session names with a file in the directory.
    #
    # @return [Array<String>]
    def names
      return [] unless Dir.exist?(@dir)

      Dir.children(@dir).filter_map do |entry|
        base = File.basename(entry, EXTENSION)
        base if entry.end_with?(EXTENSION) && base.match?(NAME_PATTERN)
      end.sort
    end

    private

    def summary_for(name)
      readable_summary(name, load(name))
    rescue SessionError => e
      Summary.new(name: name, path: path_for(name), updated_at: updated_time(name, nil), message_count: nil,
                  models: nil, aia_version: nil, error: e.message)
    end

    # :reek:FeatureEnvy -- reads the fields of the session it summarizes
    def readable_summary(name, data)
      robots = data['robots'].values
      Summary.new(name: name, path: path_for(name), updated_at: updated_time(name, data['updated_at']),
                  message_count: self.class.message_count(robots), models: models_of(robots),
                  aia_version: data['aia_version'], error: nil)
    end

    # The saved updated_at as a Time, else the file's mtime.
    #
    # @return [Time]
    def updated_time(name, text)
      (text.is_a?(String) && parse_time(text)) || file_mtime(name)
    end

    def parse_time(text)
      Time.iso8601(text)
    rescue ArgumentError
      nil
    end

    def file_mtime(name)
      File.mtime(path_for(name))
    rescue SystemCallError
      Time.at(0)
    end

    # @param skipped [Array<Summary>] unreadable files newer than the one resumed
    # @return [String]
    def skipped_note(skipped)
      "Note: skipped #{skipped.size} newer session file(s) that could not be read: " +
        skipped.map { "#{it.name} (#{it.reason})" }.join('; ')
    end

    # @param robots [Array<Hash>] saved robot entries
    # @return [Array<String>] their models, each once
    def models_of(robots)
      robots.filter_map { it['model'] }.uniq
    end

    def parse(json, path)
      data = parse_json(json, path)
      raise SessionError, "Session file #{path} is not a JSON object" unless data.is_a?(Hash)

      check_schema!(data['schema_version'], path)
      problem = SessionShape.problem(data)
      raise SessionError, "Session file #{path} has the wrong structure: #{problem}" if problem

      data
    end

    def parse_json(json, path)
      JSON.parse(json)
    rescue JSON::ParserError => e
      raise SessionError, "Session file #{path} is not valid JSON (#{e.message.lines.first.to_s.strip})"
    end

    def check_schema!(version, path)
      return if version == SCHEMA_VERSION

      raise SessionError, "Session file #{path} has schema_version #{version.inspect}; " \
                          "this aia reads version #{SCHEMA_VERSION}"
    end

    def guard_unchanged!(name, path, expected)
      current = stamp(name)
      return if current == expected
      raise SessionError, "Session file #{path} already exists; not overwriting it" if expected.nil?

      raise SessionConflictError, "Session file #{path} changed on disk since aia last read it; not overwriting it"
    end
  end
end
