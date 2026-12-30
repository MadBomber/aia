# frozen_string_literal: true

# test/aia/document_index_test.rb
#
# /index and /recall: which files are read, how they are cut into passages,
# the in-memory index, and what is shown and what is sent. The store is a
# small fake, or the real robot_lab-document_store DocumentStore held to
# its TF-IDF fallback so no embedding model is loaded or downloaded.

require_relative '../test_helper'
require 'tmpdir'
require_relative '../../lib/aia'

class DocumentIndexTest < Minitest::Test
  # Stands in for RobotLab::DocumentStore: scores by shared words.
  class FakeStore
    attr_reader :docs

    def initialize = @docs = {}
    def store(key, text) = @docs[key.to_sym] = text
    def delete(key) = @docs.delete(key.to_sym)

    def search(query, limit: 5)
      words = query.downcase.scan(/\w+/)
      @docs.map { |key, text| { key:, text:, score: words.count { text.downcase.include?(it) } / words.size.to_f } }
           .sort_by { -it[:score] }.first(limit)
    end
  end

  def setup
    @dir   = File.realpath(Dir.mktmpdir('document_index'))
    @lines = []
    @store = FakeStore.new
    AIA::Extensions.reset!
    AIA::Extensions.notifier = ->(line) { @lines << line }
    AIA::DocumentIndex.reset!
    AIA::DocumentIndex.store_factory = -> { @store }
    AIA::DocumentIndex.notifier      = ->(line) { @lines << line }
  end

  def teardown
    AIA::DocumentIndex.reset!
    AIA::Extensions.reset!
    FileUtils.rm_rf(@dir)
  end

  def write(name, content)
    path = File.join(@dir, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, content)
    path
  end

  def missing_gem!
    AIA::Extensions.detector = ->(_ext) { false }
    AIA::Extensions.loader   = ->(path) { raise LoadError, "cannot load such file -- #{path}" }
  end

  def directives = AIA::DocumentDirectives.new

  # --- DocumentSources ----------------------------------------------------------

  def test_expand_files_globs_and_what_is_not_a_file
    a = write('docs/a.md', 'alpha')
    b = write('docs/b.md', 'beta')
    FileUtils.mkdir_p(File.join(@dir, 'sub'))

    files, skipped = AIA::DocumentSources.expand(['docs/*.md', 'docs/a.md', 'sub', 'nope.md', 'none/*.txt'], cwd: @dir)

    assert_equal [a, b], files
    assert_equal [[File.join(@dir, 'sub'), 'a directory (use a glob such as DIR/**/*.md)'],
                  [File.join(@dir, 'nope.md'), 'not found'],
                  [File.join(@dir, 'none/*.txt'), 'not found']], skipped
  end

  def test_expand_caps_the_files_of_one_index
    stub_const_limit(2) do
      3.times { write("f#{it}.txt", 'x') }
      files, skipped = AIA::DocumentSources.expand(['*.txt'], cwd: @dir)

      assert_equal 2, files.size
      assert_equal [[File.join(@dir, 'f2.txt'), 'over the 2-file limit of one /index']], skipped
    end
  end

  def stub_const_limit(value)
    original = AIA::DocumentSources::MAX_FILES
    AIA::DocumentSources.send(:remove_const, :MAX_FILES)
    AIA::DocumentSources.const_set(:MAX_FILES, value)
    yield
  ensure
    AIA::DocumentSources.send(:remove_const, :MAX_FILES)
    AIA::DocumentSources.const_set(:MAX_FILES, original)
  end

  def test_read_skips_what_is_not_text
    assert_equal 'empty', AIA::DocumentSources.read(write('e.txt', "  \n"))
    assert_equal 'binary (has NUL bytes)', AIA::DocumentSources.read(write('b.bin', "ab\0cd"))
    assert_equal 'not UTF-8 text', AIA::DocumentSources.read(write("l.txt", "ab\xFFcd".b))
    assert_match(/could not be read/, AIA::DocumentSources.read(File.join(@dir, 'gone.txt')))
  end

  def test_read_skips_a_file_over_the_size_limit
    path = write('big.txt', 'x')
    File.stubs(:size).with(path).returns(2_500_000)

    assert_equal '2.5 MB, over the 1.0 MB limit', AIA::DocumentSources.read(path)
  end

  def test_format_bytes
    assert_equal '12 bytes', AIA::DocumentSources.format_bytes(12)
    assert_equal '300 KB', AIA::DocumentSources.format_bytes(300_000)
  end

  def test_passages_are_cut_at_blank_lines_and_packed
    text = "one\n\ntwo\n\n#{'x' * 25}"

    assert_equal ["one\n\ntwo", 'x' * 20, 'x' * 5], AIA::DocumentSources.passages(text, limit: 20)
    assert_equal [], AIA::DocumentSources.passages("\n\n")
  end

  # --- DocumentIndex --------------------------------------------------------------

  def test_index_and_recall
    write('a.md', "Redis is configured with REDIS_URL.\n\nThe cache expires hourly.")
    write('b.md', 'Gems are installed with bundler.')

    result = AIA::DocumentIndex.index(['*.md'], cwd: @dir)

    assert_equal [[File.join(@dir, 'a.md'), 1], [File.join(@dir, 'b.md'), 1]], result.indexed
    assert_equal 2, AIA::DocumentIndex.size
    hit = AIA::DocumentIndex.recall('redis url').first
    assert_equal [File.join(@dir, 'a.md'), 1], [hit.path, hit.number]
    assert_equal 1.0, hit.score
  end

  def test_the_backend_is_named_once
    write('a.md', 'alpha')
    AIA::DocumentIndex.index(['a.md'], cwd: @dir)
    AIA::DocumentIndex.index(['a.md'], cwd: @dir)

    assert_equal 1, @lines.size
    assert_match(/\ADocument index: .*, kept in memory for this session\.\z/, @lines.first)
    assert_includes AIA::DocumentIndex.backend_line(true), 'fastembed embeddings (BAAI/bge-small-en-v1.5)'
    assert_includes AIA::DocumentIndex.backend_line(false), 'TF-IDF word overlap (fastembed is not installed)'
  end

  def test_indexing_a_file_again_replaces_its_passages
    path = write('a.md', "one\n\n#{'x' * 1_600}")
    AIA::DocumentIndex.index(['a.md'], cwd: @dir)
    assert_equal 3, AIA::DocumentIndex.size

    File.write(path, 'short now')
    AIA::DocumentIndex.index(['a.md'], cwd: @dir)

    assert_equal({ path => 1 }, AIA::DocumentIndex.sources)
    assert_equal [:"#{path}#1"], @store.docs.keys
  end

  def test_an_embedding_failure_skips_the_file
    write('a.md', 'alpha')
    @store.define_singleton_method(:store) { |*| raise 'model download failed' }

    result = AIA::DocumentIndex.index(['a.md'], cwd: @dir)

    assert_empty result.indexed
    assert_equal [[File.join(@dir, 'a.md'), 'could not be embedded (RuntimeError: model download failed)']], result.skipped
  end

  def test_a_partial_embedding_failure_leaves_no_passages_to_recall
    path = write('notes.md', 'zebra ' * 600)
    other = write('other.md', 'bread')
    def @store.store(key, text)
      raise 'embedding failed' if key.end_with?('#3')

      super
    end

    result = AIA::DocumentIndex.index([path, other])

    assert_equal [[path, 'could not be embedded (RuntimeError: embedding failed)']], result.skipped
    assert_equal({ other => 1 }, AIA::DocumentIndex.sources)
    assert_equal [other], AIA::DocumentIndex.recall('zebra').map(&:path)
    assert_equal [:"#{other}#1"], @store.docs.keys

    File.write(path, 'short now')
    AIA::DocumentIndex.index([path])
    assert_equal [:"#{other}#1", :"#{path}#1"], @store.docs.keys
  end

  def test_a_failed_replacement_reports_the_loss_of_the_previous_passages
    path = write('notes.md', 'old')
    AIA::DocumentIndex.index([path])
    File.write(path, 'new')
    @store.define_singleton_method(:store) { |*| raise 'embedding failed' }

    result = AIA::DocumentIndex.index([path])

    assert_includes result.skipped.first.last, 'previous passages removed'
    assert_empty AIA::DocumentIndex.sources
    assert_empty @store.docs
  end

  def test_recall_on_an_empty_index_creates_no_store
    AIA::DocumentIndex.store_factory = -> { flunk 'no store needed' }

    assert_empty AIA::DocumentIndex.recall('anything')
  end

  def test_the_real_store_in_its_tfidf_fallback
    require 'robot_lab/document_store'
    AIA::DocumentIndex.store_factory = lambda {
      RobotLab::DocumentStore.new.tap { it.instance_variable_set(:@using_fastembed, false) }
    }
    write('a.md', 'Redis is configured with REDIS_URL.')
    write('b.md', 'Gems are installed with bundler.')

    AIA::DocumentIndex.index(['*.md'], cwd: @dir)
    hits = AIA::DocumentIndex.recall('configure redis')

    assert_equal File.join(@dir, 'a.md'), hits.first.path
    assert_operator hits.first.score, :>, hits.last.score
  end

  # --- the directives -------------------------------------------------------------

  def test_without_the_gem_each_directive_says_so_once
    missing_gem!

    assert_equal AIA::DocumentIndex::OUTCOME, directives.index(['a.md'])
    assert_nil directives.recall(%w[redis])
    assert_equal 1, @lines.size
    assert_match(%r{\A/index and /recall needs the robot_lab-document_store gem.*gem install robot_lab-document_store}, @lines.first)
  end

  def test_index_reports_indexed_and_skipped_files
    AIA::Extensions.detector = ->(_ext) { true }
    Dir.chdir(@dir) do
      write('a.md', 'alpha')
      write('b.bin', "a\0b")

      report = directives.index(['*'])

      assert_equal "Indexed 1 file; the index holds 1 passage.\n  a.md (1 passage)\n  skipped b.bin: binary (has NUL bytes)", report
      assert_equal "The document index holds 1 file:\n  a.md (1 passage)", directives.index([])
    end
    assert_equal [:document_store], AIA::Extensions.active
  end

  def test_index_is_shown_not_sent
    assert AIA::DirectiveProcessor.new.state_setting?('/index a.md')
    refute AIA::DirectiveProcessor.new.state_setting?('/recall --send x')
  end

  def test_recall_shows_matches_and_sends_nothing
    AIA::Extensions.detector = ->(_ext) { true }
    write('a.md', 'Redis is configured with REDIS_URL.')
    AIA::DocumentIndex.index(['a.md'], cwd: @dir)

    out, = capture_io { assert_nil directives.recall(%w[redis url]) }

    assert_includes out, 'Passages for "redis url" (shown, not sent; /recall --send QUERY sends them):'
    assert_includes out, "#1  score 1.00\n   Redis is configured with REDIS_URL."
  end

  def test_recall_send_returns_the_passages_for_the_model
    AIA::Extensions.detector = ->(_ext) { true }
    write('a.md', "Redis is configured\nwith REDIS_URL.")
    AIA::DocumentIndex.index(['a.md'], cwd: @dir)

    sent = directives.recall(%w[--send redis])
    shown_path = AIA::DocumentReport.shown(File.join(@dir, 'a.md'), Dir.pwd)

    assert_equal "Passages from my indexed documents that match \"redis\":\n\n" \
                 "[1] #{shown_path}, passage 1 (score 1.00)\nRedis is configured\nwith REDIS_URL.", sent
  end

  def test_recall_usage_and_empty_index
    AIA::Extensions.detector = ->(_ext) { true }

    out, = capture_io { assert_nil directives.recall(['--send']) }
    assert_includes out, 'Usage: /recall QUERY  |  /recall --send QUERY'

    out, = capture_io { assert_nil directives.recall(%w[--send redis]) }
    assert_includes out, 'The document index is empty.'
  end

  def test_recall_send_with_no_match_shows_and_sends_nothing
    AIA::Extensions.detector = ->(_ext) { true }
    write('a.md', 'alpha')
    AIA::DocumentIndex.index(['a.md'], cwd: @dir)
    AIA::DocumentIndex.stubs(:recall).returns([])

    out, = capture_io { assert_nil directives.recall(%w[--send zebra]) }
    assert_includes out, 'No passages in the index match "zebra".'
  end

  def test_report_snippets_and_paths
    long = 'word ' * 50

    assert_equal 161, AIA::DocumentReport.snippet(long).length
    assert_equal 'a b', AIA::DocumentReport.snippet("a\n  b")
    assert_equal 'x/a.md', AIA::DocumentReport.shown('/w/x/a.md', '/w')
    assert_equal '/v/a.md', AIA::DocumentReport.shown('/v/a.md', '/w')
  end

  def test_a_saved_session_records_only_the_indexed_paths
    assert_empty AIA::DocumentIndex.session_fields

    AIA::DocumentIndex.index([write('a.md', 'Redis is configured with REDIS_URL.')])

    assert_equal({ 'indexed_files' => [File.join(@dir, 'a.md')] }, AIA::DocumentIndex.session_fields)
  end

  def test_resuming_says_which_files_to_index_again
    assert_nil AIA::DocumentIndex.resume_note({})
    assert_nil AIA::DocumentIndex.resume_note({ 'indexed_files' => 'not a list' })
    assert_equal 'Note: the document index is not saved with the session; /index its 1 file again to /recall from them: /a.md',
                 AIA::DocumentIndex.resume_note({ 'indexed_files' => ['/a.md', 7] })

    many = (1..7).map { "/f#{it}.md" }
    assert AIA::DocumentIndex.resume_note({ 'indexed_files' => many }).end_with?('/f5.md and 2 more')
  end
end
