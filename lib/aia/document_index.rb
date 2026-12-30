# frozen_string_literal: true

# lib/aia/document_index.rb
#
# The document index behind /index and /recall: a robot_lab-document_store
# DocumentStore that lives as long as the aia process. The gem keeps its
# documents and their embeddings in memory only, so the index is per
# session: it survives /model, /clear and every crew rebuild (it is not a
# robot's memory), and it is gone when aia exits; a saved session (--session)
# does not include it.
#
# Each passage of a file (see DocumentSources) is stored under
# "PATH#N"; indexing a file again replaces its passages. The gem embeds with
# fastembed when it can load it (BAAI/bge-small-en-v1.5, downloaded once on
# first use and cached) and falls back to TF-IDF word overlap otherwise; the
# first /index or /recall says which, in one line.
#
# Without the gem, /index and /recall say in one line how to install it.
#
# A saved session (--session) records only which files were indexed, under
# "indexed_files" (a key older aia versions ignore), so that resuming it can
# say in one line that they must be indexed again.

require_relative 'extensions'
require_relative 'document_sources'
require_relative 'narration'

module AIA
  module DocumentIndex
    SETTING = '/index and /recall'
    SESSION_KEY = 'indexed_files'
    OUTCOME = 'The document index is not available.'

    # One passage /recall found.
    Hit = Data.define(:path, :number, :score, :text)

    # What one /index did: [path, passage count] read, [path, reason] skipped.
    Result = Data.define(:indexed, :skipped)

    class << self
      # @return [#call] () -> a new store (RobotLab::DocumentStore by default)
      attr_accessor :store_factory

      # @return [#call] (line) -> shows a one-line note
      attr_accessor :notifier

      # An empty index, the real store and the stderr note.
      def reset!
        @store         = nil
        @sources       = {}
        @store_factory = -> { RobotLab::DocumentStore.new }
        @notifier      = ->(line) { NarrationOutput.note(line) }
      end

      # Whether the gem is loaded (loading it, or saying once that it is missing).
      def ready?
        return false unless Extensions.require!(:document_store, setting: SETTING, outcome: OUTCOME)

        Extensions.activate(:document_store)
        true
      end

      # @return [Hash{String => Integer}] indexed path => passage count
      def sources
        @sources.transform_values(&:size)
      end

      # @return [Integer] passages in the index
      def size
        @sources.values.sum(&:size)
      end

      # Read and index the files +args+ name.
      #
      # @param args [Array<String>] file paths and globs
      # @param cwd [String]
      # @return [Result]
      def index(args, cwd: Dir.pwd)
        files, skipped = DocumentSources.expand(args, cwd: cwd)
        indexed = []
        files.each do |path|
          outcome = index_file(path)
          outcome.is_a?(String) ? skipped << [path, outcome] : indexed << [path, outcome]
        end
        Result.new(indexed: indexed, skipped: skipped)
      end

      # Index one file: its passage count, or why it was skipped.
      #
      # @param path [String]
      # @return [Integer, String]
      def index_file(path)
        replacing = @sources.key?(path)
        source = DocumentSources.read(path)
        source.is_a?(String) ? source : add(source)
      rescue StandardError => e
        lost = ' (previous passages removed)' if replacing && !@sources.key?(path)
        "could not be embedded (#{e.class}: #{e.message})#{lost}"
      end

      # The passages most like +query+, best first.
      #
      # @param query [String]
      # @param limit [Integer]
      # @return [Array<Hit>]
      def recall(query, limit: 5)
        return [] if @sources.empty?

        store.search(query, limit: limit).map { hit(it) }
      end

      # What a saved session records of the index: the indexed paths, or
      # nothing when the index is empty.
      #
      # @return [Hash]
      def session_fields
        @sources.empty? ? {} : { SESSION_KEY => @sources.keys }
      end

      # The line that says a resumed session's indexed files are not in the
      # index, or nil when it had none.
      #
      # @param data [Hash] the saved session
      # @return [String, nil]
      def resume_note(data)
        saved = data[SESSION_KEY]
        paths = saved.is_a?(Array) ? saved.grep(String) : []
        return nil if paths.empty?

        "Note: the document index is not saved with the session; /index its #{paths.size} " \
          "#{paths.size == 1 ? 'file' : 'files'} again to /recall from them: #{listed(paths)}"
      end

      # The first five of +paths+, and how many more.
      #
      # @param paths [Array<String>]
      # @return [String]
      def listed(paths)
        more = paths.size - 5
        [*paths.first(5), ("and #{more} more" if more.positive?)].compact.join(' ')
      end

      # The one line that says how passages are embedded.
      #
      # @param fastembed [Boolean]
      # @return [String]
      def backend_line(fastembed)
        how = fastembed ? 'fastembed embeddings (BAAI/bge-small-en-v1.5)' : 'TF-IDF word overlap (fastembed is not installed)'
        "Document index: #{how}, kept in memory for this session."
      end

      private

      # Store +source+'s passages, replacing any it had; the passage count.
      def add(source)
        path = source.path
        keys = []
        forget(path)
        source.passages.each_with_index { |text, i| keys << store_passage("#{path}##{i + 1}", text) }
        @sources[path] = keys
        keys.size
      rescue StandardError
        keys.each { store.delete(it) }
        raise
      end

      # Take +path+'s passages out of the store.
      def forget(path)
        Array(@sources.delete(path)).each { store.delete(it) }
      end

      # Store one passage under +key+; the key.
      def store_passage(key, text)
        store.store(key, text)
        key
      end

      def store
        @store ||= begin
          notifier.call(backend_line(fastembed?))
          store_factory.call
        end
      end

      def fastembed?
        defined?(RobotLab::DocumentStore::FASTEMBED_AVAILABLE) ? RobotLab::DocumentStore::FASTEMBED_AVAILABLE : false
      end

      # A store result ({key:, text:, score:}) as a Hit.
      def hit(result)
        path, number = result[:key].to_s.split(/#(?=\d+\z)/)
        Hit.new(path: path, number: number.to_i, score: result[:score].to_f, text: result[:text].to_s)
      end
    end

    reset!
  end
end
