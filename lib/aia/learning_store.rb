# frozen_string_literal: true

# lib/aia/learning_store.rb
#
# A plain Markdown file of learnings, one "- " bullet each, that aia reloads
# into the robots of later sessions (see Learnings). The file is meant to be
# read and edited by hand:
#
#   # aia learnings (global)
#
#   - Answer in metric units.
#   - The staging database is read-only;
#     ask before suggesting migrations.
#
# A learning that spans lines continues on lines indented by two spaces.
# Reading tolerates hand edits: blank lines, headings, "* " bullets, stray
# whitespace, and a bare line of text (taken as a learning of its own).
# Every learning is normalized (LearningText), so blank lines inside one are
# dropped.
#
# The store de-duplicates the way robot_lab's Robot#learn does (a learning
# contained in another is replaced by the longer one). Only the newest +max+
# entries are loaded; a file edited to hold more keeps them until the next
# saved learning, which trims the file to +max+ and names every entry it
# drops. #remove never drops anything else.
#
# Safety:
#   * A file that exists but cannot be read (permissions, invalid UTF-8) is
#     never written: #add and #remove raise LearningStoreError ("cannot
#     read PATH (reason)") instead. The file is read again on each call, so
#     once it is repaired the store works again.
#   * Each read-change-write holds an exclusive lock (flock on PATH.lock),
#     so two aia sessions on the same scope do not lose each other's
#     learnings.
#   * Writes go to a temp file that is fsynced and renamed over the old
#     one; a symlinked file is written through to its target.
#   * The file is created 0600. The directory is created 0700; on each write
#     aia's own directory (+dir_mode+ :private), when the user owns it, loses
#     any group and other access (never gains any).
#   * Temp files left by a session that crashed mid-write (PATH.PID.tmp for
#     a process that is gone) are removed when the lock is taken.

require 'fileutils'
require_relative 'errors'
require_relative 'learning_text'

module AIA
  class LearningStore
    DEFAULT_MAX = 20
    INDENT      = '  '
    BULLET      = /\A[-*]\s+/

    # The outcome of #add: whether the text was stored, the entries dropped
    # to keep +max+ (oldest first), and those it replaced (it contains them).
    Change = Data.define(:stored, :dropped, :replaced)

    UNCHANGED = Change.new(stored: false, dropped: [], replaced: [])

    attr_reader :path, :max

    # @param dir [String] the directory holding the learnings files
    # @param key [String] the file's base name (see LearningScope)
    # @param max [Integer] the most entries loaded and kept
    # @param title [String] the heading written at the top of the file
    # @param warn [#call] shows a one-line warning
    # @param dir_mode [Symbol] :private sets +dir+ to 0700 on each write (aia's
    #   own directory); :as_is leaves an existing one alone
    def initialize(dir:, key:, max: DEFAULT_MAX, title: "aia learnings (#{key})",
                   warn: ->(line) { $stderr.puts(line) }, dir_mode: :private)
      @dir        = dir
      @path       = File.join(dir, "#{key}.md")
      @max        = max
      @title      = title
      @warn       = warn
      @dir_mode   = dir_mode
      @warned     = false
    end

    # Where the learnings are kept, for display.
    #
    # @return [String]
    def location
      @path
    end

    # The stored learnings, oldest first; the newest +max+ when the file
    # holds more. An unreadable file warns (once until it reads again) and
    # reads as empty.
    #
    # @return [Array<String>]
    def entries
      all_entries.last(@max)
    rescue LearningStoreError => e
      warn_once("Warning: #{e.message}; no learnings loaded from it, and aia will not write to it until it can be read.")
      []
    end

    # How many stored learnings are not loaded because the file holds more
    # than +max+.
    #
    # @return [Integer]
    def unloaded
      [all_entries.size - @max, 0].max
    rescue LearningStoreError
      0
    end

    # Store +text+ (normalized), replacing any entry it contains, unless an
    # entry already contains it; then drop the oldest entries beyond +max+.
    #
    # @param text [String]
    # @return [Change]
    # @raise [LearningStoreError] when the file cannot be read
    def add(text)
      text = LearningText.normalize(text)
      return UNCHANGED if text.empty?

      update { |list| added(list, text) }
    end

    # Remove +text+ (an exact entry, after normalizing).
    #
    # @param text [String]
    # @return [String, nil] the removed entry; nil when it was not stored
    # @raise [LearningStoreError] when the file cannot be read
    def remove(text)
      target = LearningText.normalize(text)
      update { |list| list.include?(target) ? [list - [target], target] : [nil, nil] }
    end

    # +list+ with +text+ learned the way Robot#learn does it: entries that
    # +text+ contains are dropped, and +text+ is appended unless a remaining
    # entry contains it. An exact entry is not stored again (Robot#learn
    # moves it to the end; the file keeps its order).
    #
    # @param list [Array<String>]
    # @param text [String] stripped learning text
    # @return [Array(Array<String>, Boolean)] the new list and whether text was stored
    def self.merge(list, text)
      return [list, false] if text.empty? || list.include?(text)

      kept = list.reject { text.include?(it) }
      return [list, false] if kept.any? { it.include?(text) }

      [kept << text, true]
    end

    # The learnings in a learnings file's text, oldest first, normalized.
    #
    # @param content [String]
    # @return [Array<String>]
    def self.parse(content)
      items = []
      content.each_line(chomp: true) { |line| parse_line(items, line) }
      items.map { LearningText.normalize(it.join("\n")) }.reject(&:empty?)
    end

    # Fold one line into +items+ (each an Array of the item's lines). Blank
    # lines and headings are skipped; an indented line continues the item.
    def self.parse_line(items, line)
      current = items.last
      if line.match?(/\A\s+\S/) && current
        current.push(line.delete_prefix(INDENT))
      elsif !line.strip.empty? && !line.start_with?('#')
        items << [line.strip.sub(BULLET, '')]
      end
    end
    private_class_method :parse_line

    # The file text for +list+ under a +title+ heading.
    #
    # @param list [Array<String>]
    # @param title [String]
    # @return [String]
    def self.render(list, title)
      bullets = list.map { |text| "- #{text.gsub(/\n(?=.)/, "\n#{INDENT}")}\n" }
      "# #{title}\n\n#{bullets.join}"
    end

    private

    # [new list, Change] for adding normalized +text+ to the full +list+.
    def added(list, text)
      merged, stored = self.class.merge(list, text)
      return [nil, UNCHANGED] unless stored

      dropped = merged.size > @max ? merged.shift(merged.size - @max) : []
      [merged, Change.new(stored: true, dropped: dropped, replaced: list - merged - dropped)]
    end

    # Under the lock: read every entry, yield them, and write the list the
    # block returns (nil: write nothing). Returns the block's second value.
    def update
      prepare_dir
      File.open("#{@path}.lock", 'a', 0o600) do |lock|
        lock.flock(File::LOCK_EX)
        remove_orphans
        list, result = yield all_entries
        write(list) if list
        result
      end
    end

    # Every entry in the file, oldest first.
    #
    # @raise [LearningStoreError] when the file exists but cannot be read
    def all_entries
      return [] unless File.exist?(@path)

      self.class.parse(read_file)
    end

    def read_file
      text = File.read(@path, encoding: 'UTF-8')
      raise ArgumentError, 'invalid UTF-8' unless text.valid_encoding?

      @warned = false # a later failure is worth a new warning
      text
    rescue SystemCallError, IOError, ArgumentError, EncodingError => e
      raise LearningStoreError, "cannot read #{@path} (#{e.message})"
    end

    # Create the directory 0700, or take group and other access off aia's
    # own (never adding any, so a read-only directory stays read-only).
    def prepare_dir
      dir     = @dir
      existed = Dir.exist?(dir)
      FileUtils.mkdir_p(dir, mode: 0o700)
      return unless (@dir_mode == :private || !existed) && File.owned?(dir)

      mode = File.stat(dir).mode & 0o777
      File.chmod(mode & ~0o077, dir) unless mode.nobits?(0o077)
    end

    # The file writes go to: a symlink's target, so the link stays.
    def target_path
      path = @path
      File.symlink?(path) ? File.realpath(path) : path
    end

    # Remove the temp files of writes that never finished: TARGET.PID.tmp
    # for a process that is gone, or this one (no write of ours is running
    # while we hold the lock).
    def remove_orphans
      target = target_path
      Dir.glob("#{target}.*.tmp").each do |temp|
        pid = temp.delete_prefix("#{target}.").delete_suffix('.tmp')
        FileUtils.rm_f(temp) if pid.match?(/\A\d+\z/) && gone?(pid.to_i)
      end
    rescue SystemCallError
      nil # best effort: a leftover temp file harms nothing
    end

    # True when no process +pid+ is running (or it is this one).
    def gone?(pid)
      return true if pid == Process.pid

      Process.kill(0, pid)
      false
    rescue Errno::ESRCH
      true
    rescue Errno::EPERM
      false
    end

    # Write +list+ through a synced temp file renamed over the file (over a
    # symlink's target, so the link stays).
    def write(list)
      target = target_path
      temp   = "#{target}.#{Process.pid}.tmp"
      File.open(temp, 'w', 0o600) do |file|
        file.write(self.class.render(list, @title))
        file.fsync
      end
      File.rename(temp, target)
    ensure
      FileUtils.rm_f(temp) if temp && File.exist?(temp)
    end

    def warn_once(line)
      return if @warned

      @warned = true
      @warn.call(line)
    end
  end
end
