# frozen_string_literal: true

# test/aia/learning_store_test.rb
#
# AIA::LearningStore: the hand-editable learnings file. Every test works in
# its own temporary directory.

require_relative '../test_helper'
require 'tmpdir'
require 'robot_lab'
require_relative '../../lib/aia/learning_store'

class LearningStoreTest < Minitest::Test
  def setup
    @root     = Dir.mktmpdir('learning_store')
    @dir      = File.join(@root, 'learnings')
    @warnings = []
  end

  def teardown
    FileUtils.chmod_R(0o700, @root) if File.exist?(@root)
    FileUtils.rm_rf(@root)
  end

  def store(max: 20, key: 'global')
    AIA::LearningStore.new(dir: @dir, key: key, max: max, warn: ->(line) { @warnings << line })
  end

  def write_file(text, key: 'global')
    FileUtils.mkdir_p(@dir)
    File.write(File.join(@dir, "#{key}.md"), text)
  end

  # --- reading -------------------------------------------------------------------

  def test_a_missing_file_has_no_entries
    assert_empty store.entries
    refute File.exist?(@dir), 'reading must not create the directory'
  end

  def test_reading_tolerates_hand_edits
    write_file(<<~MD)
      # My learnings

      - Answer in metric units.
        \t
      *   Prefer short answers.
      A bare line is a learning too.
         - an indented bullet with nothing before it would continue, but
      ## a heading is ignored
    MD
    write_file("\n  - stray leading spaces\n- second\n", key: 'other')

    assert_equal ['Answer in metric units.', 'Prefer short answers.',
                  "A bare line is a learning too.\n - an indented bullet with nothing before it would continue, but"],
                 store.entries
    assert_equal ['stray leading spaces', 'second'], store(key: 'other').entries
  end

  def test_multi_line_learnings_round_trip
    texts = ["Line one\nline two", "Has a blank\n\ninside it", "- looks like a bullet\n# looks like a heading"]
    texts.each { store.add(it) }

    assert_equal texts, store.entries
  end

  def test_render_indents_continuation_lines
    assert_equal "# t\n\n- a\n  b\n\n  c\n", AIA::LearningStore.render(["a\nb\n\nc"], 't')
  end

  def test_an_unreadable_file_warns_once_and_reads_empty
    FileUtils.mkdir_p(File.join(@dir, 'global.md')) # a directory where the file should be
    learnings = store

    assert_empty learnings.entries
    assert_empty learnings.entries
    assert_equal 1, @warnings.size
    assert_match(/\AWarning: cannot read learnings file .*global\.md \(.+\); no learnings loaded from it\.\z/, @warnings.first)
  end

  def test_invalid_utf8_warns_instead_of_raising
    FileUtils.mkdir_p(@dir)
    File.binwrite(File.join(@dir, 'global.md'), "- broken \xC3\n".b)

    assert_empty store.entries
    assert_equal 1, @warnings.size
  end

  def test_only_the_newest_max_entries_are_read
    write_file("- one\n- two\n- three\n")

    assert_equal %w[two three], store(max: 2).entries
  end

  # --- writing -------------------------------------------------------------------

  def test_add_creates_a_private_file_in_a_private_directory
    change = store.add('  Answer in metric units.  ')

    assert change.stored
    assert_empty change.dropped
    assert_equal 0o700, File.stat(@dir).mode & 0o777
    assert_equal 0o600, File.stat(store.path).mode & 0o777
    assert_equal "# aia learnings (global)\n\n- Answer in metric units.\n", File.read(store.path)
    assert_equal ['global.md'], Dir.children(@dir), 'no temp file is left behind'
  end

  def test_add_deduplicates_like_robot_lab
    learnings = store
    learnings.add('use metric')

    refute learnings.add('metric').stored, 'contained in an entry'
    assert learnings.add('always use metric units').stored, 'contains an entry'
    assert_equal ['always use metric units'], learnings.entries
  end

  def test_add_of_empty_text_stores_nothing
    refute store.add('   ').stored
    refute File.exist?(store.path)
  end

  def test_add_drops_the_oldest_beyond_max
    learnings = store(max: 2)
    learnings.add('one')
    learnings.add('two')
    change = learnings.add('three')

    assert change.stored
    assert_equal ['one'], change.dropped
    assert_equal %w[two three], learnings.entries
  end

  def test_remove_and_include
    learnings = store
    learnings.add('one')
    learnings.add('two')

    assert learnings.include?('one ')
    assert_equal 'one', learnings.remove('one')
    assert_nil learnings.remove('one')
    refute learnings.include?('one')
    assert_equal ['two'], learnings.entries
  end

  def test_clear
    learnings = store
    assert_equal 0, learnings.clear
    refute File.exist?(learnings.path)

    learnings.add('one')
    learnings.add('two')

    assert_equal 2, learnings.clear
    assert_empty learnings.entries
  end

  def test_a_failed_write_leaves_the_old_file_and_no_temp_file
    learnings = store
    learnings.add('one')
    File.stubs(:rename).raises(Errno::EACCES)

    assert_raises(Errno::EACCES) { learnings.add('two') }
    assert_equal ['one'], learnings.entries
    assert_equal ['global.md'], Dir.children(@dir)
  end

  # --- merge -------------------------------------------------------------------------

  def test_merge_matches_robot_learn
    assert_equal [%w[a b], true], AIA::LearningStore.merge(%w[a], 'b')
    assert_equal [['ab'], true], AIA::LearningStore.merge(%w[a b], 'ab')
    assert_equal [%w[abc], false], AIA::LearningStore.merge(%w[abc], 'b')
    assert_equal [%w[a], false], AIA::LearningStore.merge(%w[a], '')
  end

  def test_merge_agrees_with_a_real_robot
    robot = RobotLab.build(name: 'Tobor', model: 'gpt-4o-mini', system_prompt: 'x')
    list  = []
    ['use metric', 'metric', 'always use metric units', 'prefer tabs', 'prefer tabs'].each do |text|
      robot.learn(text)
      list, = AIA::LearningStore.merge(list, text)
    end

    assert_equal robot.learnings, list
  end
end
