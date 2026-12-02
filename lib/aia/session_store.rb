# frozen_string_literal: true

# lib/aia/session_store.rb
#
# Plain file store for saved chat sessions: one JSON file per session,
# <dir>/<name>.json. The directory is injected so the store can be tested
# against a tmpdir; SessionStore.dir_for(config) gives the configured one
# (sessions.dir, else <paths.aia_dir>/sessions).
#
# Files are written atomically (temp file + rename) with mode 0600 in a 0700
# directory. A file that is not valid JSON, or carries a schema_version this
# aia does not know, raises AIA::SessionError with a one-line message and is
# never overwritten.

require 'json'
require 'fileutils'
require 'time'
require_relative 'errors'

module AIA
  # Raised for session file problems: a bad name, an unreadable file, or a
  # file that changed on disk since aia last read or wrote it.
  class SessionError < Error; end

  class SessionStore
    SCHEMA_VERSION = 1
    EXTENSION      = '.json'
    NAME_PATTERN   = /\A[A-Za-z0-9][A-Za-z0-9._-]{0,63}\z/
    FILE_MODE      = 0o600
    DIR_MODE       = 0o700

    # One line of --list-sessions. +error+ is set (and the rest nil) for a
    # file that could not be read.
    Summary = Data.define(:name, :updated_at, :message_count, :models, :error)

    attr_reader :dir

    # The configured sessions directory: sessions.dir when set, otherwise
    # <paths.aia_dir>/sessions.
    #
    # @param config [AIA::Config]
    # @return [String] an absolute path
    def self.dir_for(config)
      sessions = config.respond_to?(:sessions) ? config.sessions : nil
      custom   = sessions.respond_to?(:dir) ? sessions.dir : nil
      return File.expand_path(custom.to_s) unless custom.to_s.strip.empty?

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
    def initialize(dir:)
      @dir = dir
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
    # @raise [AIA::SessionError] when the file is missing, not JSON, or of an unknown schema
    def load(name)
      path = path_for(name)
      raise SessionError, "No saved session named '#{name}' in #{@dir}" unless File.file?(path)

      parse(File.read(path), path)
    rescue SystemCallError => e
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
    # @raise [AIA::SessionError]
    def save(name, data, expected: :any)
      path = path_for(name)
      guard_unchanged!(name, path, expected) unless expected == :any
      ensure_dir
      write_atomically(path, JSON.pretty_generate(data))
      stamp(name)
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

    # Every session file in the directory, newest first. Unreadable files
    # are listed with an error instead of being skipped.
    #
    # @return [Array<Summary>]
    def summaries
      names.map { summary_for(it) }.sort_by { |summary| summary.updated_at.to_s }.reverse
    end

    # The name of the most recently updated readable session, or nil.
    #
    # @return [String, nil]
    def most_recent
      summaries.find { |summary| summary.error.nil? }&.name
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
      data   = load(name)
      robots = Hash(data['robots']).values
      Summary.new(name: name, updated_at: data['updated_at'], error: nil,
                  message_count: self.class.message_count(robots), models: models_of(robots))
    rescue SessionError => e
      Summary.new(name: name, updated_at: nil, message_count: nil, models: nil, error: e.message)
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

      raise SessionError, "Session file #{path} changed on disk since aia last read it; not overwriting it"
    end

    def ensure_dir
      return if Dir.exist?(@dir)

      FileUtils.mkdir_p(@dir)
      File.chmod(DIR_MODE, @dir)
    end

    def write_atomically(path, content)
      temp = "#{path}.#{Process.pid}.tmp"
      File.open(temp, 'w', FILE_MODE) { |file| file.write(content) }
      File.chmod(FILE_MODE, temp)
      File.rename(temp, path)
    rescue StandardError
      FileUtils.rm_f(temp)
      raise
    end
  end
end
