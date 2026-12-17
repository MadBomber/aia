# frozen_string_literal: true

# lib/aia/document_sources.rb
#
# What /index PATH... reads: each argument is a file or a glob
# ("docs/**/*.md"), taken from the current directory. A file is skipped,
# with the reason, when it is a directory, missing, larger than MAX_BYTES,
# empty, or not UTF-8 text (a NUL byte or invalid UTF-8). At most MAX_FILES
# files are read per /index; the rest are skipped. Passages are cut from a
# file at blank lines, PASSAGE_CHARS characters at most.

module AIA
  module DocumentSources
    MAX_FILES     = 200
    MAX_BYTES     = 1_000_000
    PASSAGE_CHARS = 1_500
    GLOB_CHARS    = /[*?\[{]/

    # A file /index read, and its passages.
    Source = Data.define(:path, :passages)

    # The files +args+ name and the skipped paths with their reasons.
    #
    # @param args [Array<String>] file paths and globs
    # @param cwd [String] where relative paths are taken from
    # @return [Array(Array<String>, Array<Array(String, String)>)] [files, skipped]
    def self.expand(args, cwd: Dir.pwd)
      paths = args.flat_map { |arg| matches(arg, cwd) }.uniq
      files, skipped = paths.partition { |path| File.file?(path) }
      extra = files.drop(MAX_FILES).map { |path| [path, "over the #{MAX_FILES}-file limit of one /index"] }
      [files.first(MAX_FILES), skipped.map { [it, not_a_file(it)] } + extra]
    end

    # Why +path+, which is not a file, was skipped.
    #
    # @param path [String]
    # @return [String]
    def self.not_a_file(path)
      File.directory?(path) ? 'a directory (use a glob such as DIR/**/*.md)' : 'not found'
    end

    # The paths one argument names: the glob's matches (the glob itself,
    # reported as not found, when nothing matches), or the path.
    #
    # @param arg [String]
    # @param cwd [String]
    # @return [Array<String>] absolute paths
    def self.matches(arg, cwd)
      path = File.expand_path(arg, cwd)
      return [path] unless arg.match?(GLOB_CHARS)

      found = Dir.glob(path)
      found.empty? ? [path] : found
    end

    # Read +path+ into a Source, or say why it was skipped.
    #
    # @param path [String]
    # @return [Source, String] the Source, or the reason it was skipped
    def self.read(path)
      size = File.size(path)
      return "#{format_bytes(size)}, over the #{format_bytes(MAX_BYTES)} limit" if size > MAX_BYTES

      problem = text_problem(File.binread(path))
      problem || Source.new(path: path, passages: passages(File.read(path, encoding: 'UTF-8')))
    rescue SystemCallError => e
      "could not be read (#{e.message})"
    end

    # Why +bytes+ is not text to index, or nil.
    #
    # @param bytes [String] the file's bytes
    # @return [String, nil]
    def self.text_problem(bytes)
      return 'empty' if bytes.strip.empty?
      return 'binary (has NUL bytes)' if bytes.include?("\0")

      'not UTF-8 text' unless bytes.dup.force_encoding(Encoding::UTF_8).valid_encoding?
    end

    # Cut +text+ into passages at blank lines, each at most +limit+
    # characters; a paragraph longer than that is cut into pieces.
    #
    # @param text [String]
    # @param limit [Integer]
    # @return [Array<String>]
    def self.passages(text, limit: PASSAGE_CHARS)
      paragraphs = text.split(/\n\s*\n/).map(&:strip).reject(&:empty?)
      pack(paragraphs.flat_map { |para| para.scan(/.{1,#{limit}}/m) }, limit)
    end

    # Join consecutive +pieces+ with a blank line while they fit in +limit+.
    #
    # @param pieces [Array<String>]
    # @param limit [Integer]
    # @return [Array<String>]
    def self.pack(pieces, limit)
      pieces.each_with_object([]) do |piece, packed|
        last = packed.last
        last && last.length + piece.length + 2 <= limit ? last << "\n\n" << piece : packed << piece.dup
      end
    end

    # "1.2 MB", "300 KB", "12 bytes".
    #
    # @param bytes [Integer]
    # @return [String]
    def self.format_bytes(bytes)
      return "#{bytes} bytes" if bytes < 1_000
      return "#{(bytes / 1_000.0).round} KB" if bytes < 1_000_000

      "#{(bytes / 1_000_000.0).round(1)} MB"
    end
  end
end
