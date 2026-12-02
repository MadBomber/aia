# frozen_string_literal: true

# lib/aia/document_report.rb
#
# The text /index and /recall show, and the passages /recall --send gives
# the model. Paths are shown relative to the current directory when they
# are inside it.

module AIA
  module DocumentReport
    SNIPPET_CHARS = 160

    module_function

    # What one /index did.
    #
    # @param result [DocumentIndex::Result]
    # @param total [Integer] passages in the index afterwards
    # @param cwd [String]
    # @return [String]
    def indexed(result, total:, cwd: Dir.pwd)
      lines = result.indexed.map { |path, count| "  #{shown(path, cwd)} (#{plural(count, 'passage')})" }
      lines += result.skipped.map { |path, reason| "  skipped #{shown(path, cwd)}: #{reason}" }
      head = "Indexed #{plural(result.indexed.size, 'file')}; the index holds #{plural(total, 'passage')}."
      [head, *lines].join("\n")
    end

    # The files in the index (/index with no arguments).
    #
    # @param sources [Hash{String => Integer}] path => passage count
    # @param cwd [String]
    # @return [String]
    def listing(sources, cwd: Dir.pwd)
      return 'The document index is empty. Add files with /index PATH... (globs such as docs/**/*.md work).' if sources.empty?

      lines = sources.map { |path, count| "  #{shown(path, cwd)} (#{plural(count, 'passage')})" }
      ["The document index holds #{plural(sources.size, 'file')}:", *lines].join("\n")
    end

    # The matches /recall shows: source, passage number, score and the
    # passage's opening words.
    #
    # @param query [String]
    # @param hits [Array<DocumentIndex::Hit>]
    # @param cwd [String]
    # @return [String]
    def matches(query, hits, cwd: Dir.pwd)
      return "No passages in the index match #{query.inspect}." if hits.empty?

      lines = hits.each_with_index.map do |hit, i|
        "#{i + 1}. #{shown(hit.path, cwd)} ##{hit.number}  score #{format('%.2f', hit.score)}\n   #{snippet(hit.text)}"
      end
      ["Passages for #{query.inspect} (shown, not sent; /recall --send QUERY sends them):", *lines].join("\n")
    end

    # The passages /recall --send gives the model, in full.
    #
    # @param query [String]
    # @param hits [Array<DocumentIndex::Hit>]
    # @param cwd [String]
    # @return [String]
    def context(query, hits, cwd: Dir.pwd)
      blocks = hits.each_with_index.map do |hit, i|
        "[#{i + 1}] #{shown(hit.path, cwd)}, passage #{hit.number} (score #{format('%.2f', hit.score)})\n#{hit.text}"
      end
      ["Passages from my indexed documents that match #{query.inspect}:", *blocks].join("\n\n")
    end

    # The first SNIPPET_CHARS characters of +text+ on one line.
    def snippet(text)
      flat = text.to_s.gsub(/\s+/, ' ').strip
      flat.length > SNIPPET_CHARS ? "#{flat[0, SNIPPET_CHARS]}…" : flat
    end

    # +path+ relative to +cwd+ when it is inside it.
    def shown(path, cwd)
      prefix = File.join(cwd, '')
      path.start_with?(prefix) ? path.delete_prefix(prefix) : path
    end

    def plural(count, word)
      "#{count} #{word}#{'s' unless count == 1}"
    end
  end
end
