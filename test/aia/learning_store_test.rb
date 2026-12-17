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

  def store(max: 20, key: 'global', dir_mode: :private)
    AIA::LearningStore.new(dir: @dir, key: key, max: max, warn: ->(line) { @warnings << line }, dir_mode: dir_mode)
  end

  # The files in the learnings directory, without the lock file.
  def files
    Dir.children(@dir).reject { it.end_with?('.lock') }.sort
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
    texts = ["Line one\nline two", "- looks like a bullet\n# looks like a heading", "Indented\n    continuation"]
    texts.each { store.add(it) }

    assert_equal texts, store.entries
  end

  def test_blank_and_whitespace_only_lines_are_normalized_away_on_both_sides
    learnings = store
    learnings.add("Has a blank\n\ninside it")
    learnings.add("Whitespace-only\n   \t\nline  ")
    write_file(File.read(learnings.path) + "- Hand edit\n\n  with a gap  \n  and trailing spaces\n")

    assert_equal ["Has a blank\ninside it", "Whitespace-only\nline", "Hand edit\nwith a gap\nand trailing spaces"], learnings.entries
    assert_equal(learnings.entries, learnings.entries.map { AIA::LearningText.normalize(it) })
  end

  def test_render_indents_continuation_lines
    assert_equal "# t\n\n- a\n  b\n  c\n", AIA::LearningStore.render(["a\nb\nc"], 't')
  end

  def test_an_unreadable_file_warns_once_and_reads_empty
    FileUtils.mkdir_p(File.join(@dir, 'global.md')) # a directory where the file should be
    learnings = store

    assert_empty learnings.entries
    assert_empty learnings.entries
    assert_equal 1, @warnings.size
    assert_match(/\AWarning: cannot read .*global\.md \(.+\); no learnings loaded from it, /, @warnings.first)
    assert @warnings.first.end_with?('and aia will not write to it until it can be read.')
  end

  def test_a_file_with_a_bad_byte_is_never_overwritten
    FileUtils.mkdir_p(@dir)
    original = "- broken \xE9 byte\n- keep me\n".b
    File.binwrite(File.join(@dir, 'global.md'), original)
    learnings = store

    assert_empty learnings.entries
    error = assert_raises(AIA::LearningStoreError) { learnings.add('new one') }
    assert_match(/\Acannot read .*global\.md \(invalid UTF-8\)\z/, error.message)
    assert_raises(AIA::LearningStoreError) { learnings.remove('keep me') }
    assert_equal original, File.binread(learnings.path)
  end

  def test_a_repaired_file_is_used_again
    write_file("- keep me\n")
    File.chmod(0o000, File.join(@dir, 'global.md'))
    learnings = store

    assert_empty learnings.entries
    assert_raises(AIA::LearningStoreError) { learnings.add('new one') }
    File.chmod(0o600, learnings.path)

    assert_equal ['keep me'], learnings.entries
    assert learnings.add('new one').stored
    assert_equal ['keep me', 'new one'], learnings.entries
  end

  def test_a_new_failure_after_a_repair_warns_again
    write_file("- keep me\n")
    File.chmod(0o000, File.join(@dir, 'global.md'))
    learnings = store
    learnings.entries
    File.chmod(0o600, learnings.path)
    learnings.entries
    File.chmod(0o000, learnings.path)
    learnings.entries

    assert_equal 2, @warnings.size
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
    assert_equal ['global.md'], files, 'no temp file is left behind'
  end

  def test_an_existing_directory_of_aias_own_is_made_private
    FileUtils.mkdir_p(@dir, mode: 0o755)
    File.chmod(0o755, @dir)
    store.add('one')

    assert_equal 0o700, File.stat(@dir).mode & 0o777
  end

  def test_a_read_only_directory_of_aias_own_is_not_made_writable
    FileUtils.mkdir_p(@dir)
    File.chmod(0o550, @dir)

    assert_raises(Errno::EACCES) { store.add('one') }
    assert_equal 0o500, File.stat(@dir).mode & 0o777
  end

  def test_orphaned_temp_files_of_gone_processes_are_removed
    FileUtils.mkdir_p(@dir)
    dead = fork { exit!(0) }
    Process.wait(dead)
    names = ["global.md.#{dead}.tmp", "global.md.#{Process.pid}.tmp", "global.md.#{Process.ppid}.tmp",
             'global.md.notapid.tmp', "other.md.#{dead}.tmp"]
    names.each { File.write(File.join(@dir, it), 'partial') }

    store.add('one')

    assert_equal ["global.md.#{Process.ppid}.tmp", 'global.md.notapid.tmp', "other.md.#{dead}.tmp"].sort,
                 Dir.children(@dir).grep(/\.tmp\z/).sort
  end

  def test_an_existing_directory_named_by_the_user_is_left_as_it_is
    FileUtils.mkdir_p(@dir)
    File.chmod(0o755, @dir)
    store(dir_mode: :as_is).add('one')

    assert_equal 0o755, File.stat(@dir).mode & 0o777
  end

  def test_a_directory_named_by_the_user_is_created_private
    store(dir_mode: :as_is).add('one')

    assert_equal 0o700, File.stat(@dir).mode & 0o777
  end

  def test_the_write_is_synced_before_the_rename
    File.any_instance.expects(:fsync).twice # the temp file, then the directory (PrivateFile)

    store.add('one')
  end

  def test_a_symlinked_file_is_written_through_to_its_target
    target = File.join(@root, 'elsewhere.md')
    File.write(target, "- one\n")
    FileUtils.mkdir_p(@dir)
    File.symlink(target, File.join(@dir, 'global.md'))

    store.add('two')

    assert File.symlink?(File.join(@dir, 'global.md'))
    assert_equal %w[one two], AIA::LearningStore.parse(File.read(target))
  end

  def test_two_sessions_writing_at_once_keep_every_learning
    store.add('seed')
    pids = Array.new(2) do |worker|
      fork do
        mine = store(max: 50)
        10.times { mine.add("worker #{worker} learning #{it}") }
        exit!(0)
      end
    end
    pids.each { Process.wait(it) }

    assert_equal 21, store(max: 50).entries.size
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

  def test_add_names_the_entries_it_replaces
    learnings = store
    learnings.add('metric')
    change = learnings.add('always use metric units')

    assert_equal ['metric'], change.replaced
    assert_empty change.dropped
  end

  def test_remove
    learnings = store
    learnings.add('one')
    learnings.add('two')

    assert_equal 'one', learnings.remove('one ')
    assert_nil learnings.remove('one')
    assert_equal ['two'], learnings.entries
  end

  # --- a file holding more than max ------------------------------------------------

  def test_extra_entries_are_kept_until_a_save_and_then_each_is_named
    write_file("- one\n- two\n- three\n- four\n")
    learnings = store(max: 2)

    assert_equal %w[three four], learnings.entries
    assert_equal 2, learnings.unloaded
    assert_equal 'three', learnings.remove('three')
    assert_equal %w[one two four], AIA::LearningStore.parse(File.read(learnings.path)), 'remove drops nothing else'

    change = learnings.add('five')

    assert_equal %w[one two], change.dropped
    assert_equal %w[four five], AIA::LearningStore.parse(File.read(learnings.path))
    assert_equal 0, learnings.unloaded
  end

  def test_a_failed_write_leaves_the_old_file_and_no_temp_file
    learnings = store
    learnings.add('one')
    File.stubs(:rename).raises(Errno::EACCES)

    assert_raises(Errno::EACCES) { learnings.add('two') }
    assert_equal ['one'], learnings.entries
    assert_equal ['global.md'], files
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
