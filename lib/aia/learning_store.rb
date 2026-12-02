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
#
# The store de-duplicates the way robot_lab's Robot#learn does (a learning
# contained in another is dropped in favour of the longer one) and keeps at
# most +max+ entries, dropping the oldest. Writes are atomic (a temp file
# renamed over the old one); the file is created 0600 in a 0700 directory.

require 'fileutils'

module AIA
  class LearningStore
    DEFAULT_MAX = 20
    INDENT      = '  '
    BULLET      = /\A[-*]\s+/

    # The outcome of #add: whether the text was stored, and the entries
    # dropped to make room (oldest first).
    Change = Data.define(:stored, :dropped)

    attr_reader :path, :max

    # @param dir [String] the directory holding the learnings files
    # @param key [String] the file's base name (see LearningScope)
    # @param max [Integer] the most entries kept
    # @param title [String] the heading written at the top of the file
    # @param warn [#call] shows a one-line warning
    def initialize(dir:, key:, max: DEFAULT_MAX, title: "aia learnings (#{key})", warn: ->(line) { $stderr.puts(line) })
      @dir    = dir
      @path   = File.join(dir, "#{key}.md")
      @max    = max
      @title  = title
      @warn   = warn
      @warned = false
    end

    # The stored learnings, oldest first; the newest +max+ when the file
    # holds more. An unreadable file warns once and reads as empty.
    #
    # @return [Array<String>]
    def entries
      return [] unless File.exist?(@path)

      self.class.parse(File.read(@path, encoding: 'UTF-8')).last(@max)
    rescue SystemCallError, IOError, ArgumentError, EncodingError => e
      warn_once("Warning: cannot read learnings file #{@path} (#{e.message}); no learnings loaded from it.")
      []
    end

    # @param text [String]
    def include?(text)
      entries.include?(text.to_s.strip)
    end

    # Store +text+, dropping any entry it contains, unless an entry already
    # contains it; then drop the oldest entries beyond +max+.
    #
    # @param text [String]
    # @return [Change]
    def add(text)
      list, stored = self.class.merge(entries, text.to_s.strip)
      return Change.new(stored: false, dropped: []) unless stored

      dropped = list.size > @max ? list.shift(list.size - @max) : []
      write(list)
      Change.new(stored: true, dropped: dropped)
    end

    # Remove +text+ (an exact entry).
    #
    # @param text [String]
    # @return [String, nil] the removed entry; nil when it was not stored
    def remove(text)
      list    = entries
      removed = list.delete(text.to_s.strip)
      write(list) if removed
      removed
    end

    # Remove every entry.
    #
    # @return [Integer] how many there were
    def clear
      count = entries.size
      write([]) if count.positive?
      count
    end

    # +list+ with +text+ learned the way Robot#learn does it: entries that
    # +text+ contains are dropped, and +text+ is appended unless a remaining
    # entry contains it.
    #
    # @param list [Array<String>]
    # @param text [String] stripped learning text
    # @return [Array(Array<String>, Boolean)] the new list and whether text was stored
    def self.merge(list, text)
      return [list, false] if text.empty?

      kept = list.reject { text.include?(it) }
      return [list, false] if kept.any? { it.include?(text) }

      [kept << text, true]
    end

    # The learnings in a learnings file's text, oldest first.
    #
    # @param content [String]
    # @return [Array<String>]
    def self.parse(content)
      items = []
      content.each_line(chomp: true) { |line| parse_line(items, line) }
      items.map { |lines| lines.join("\n").strip }.reject(&:empty?)
    end

    # Fold one line into +items+ (each an Array of the item's lines). A blank
    # line stays with the item only when an indented line follows it.
    def self.parse_line(items, line)
      current = items.last
      if line.strip.empty?
        current&.push('')
      elsif line.match?(/\A\s/) && current
        current.push(line.delete_prefix(INDENT))
      elsif !line.start_with?('#')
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

    def write(list)
      FileUtils.mkdir_p(@dir, mode: 0o700)
      temp = "#{@path}.#{Process.pid}.tmp"
      File.open(temp, 'w', 0o600) { it.write(self.class.render(list, @title)) }
      File.rename(temp, @path)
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
