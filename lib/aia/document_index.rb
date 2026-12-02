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

require_relative 'extensions'
require_relative 'document_sources'
require_relative 'narration'

module AIA
  module DocumentIndex
    SETTING = '/index and /recall'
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
        source = DocumentSources.read(path)
        source.is_a?(String) ? source : add(source)
      rescue StandardError => e
        "could not be embedded (#{e.class}: #{e.message})"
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
        forget(path)
        keys = source.passages.each_with_index.map { |text, i| store_passage("#{path}##{i + 1}", text) }
        @sources[path] = keys
        keys.size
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
