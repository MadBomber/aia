# frozen_string_literal: true

# test/aia/session_store_test.rb

require_relative '../test_helper'
require_relative 'support/session_doubles'

class SessionStoreTest < Minitest::Test
  include SessionDoubles

  def doc(updated_at: '2026-12-01T10:00:00Z', robots: {})
    { 'schema_version' => AIA::SessionStore::SCHEMA_VERSION, 'updated_at' => updated_at, 'robots' => robots }
  end

  # --- names ---

  def test_validate_name_accepts_letters_digits_dot_dash_underscore
    assert_equal 'work-2026_v1.2', AIA::SessionStore.validate_name!('work-2026_v1.2')
  end

  def test_validate_name_rejects_unsafe_names
    ['', '.hidden', '-flag', 'a/b', '../x', 'a\\b', 'sp ace', 'x' * 65].each do |bad|
      error = assert_raises(AIA::SessionError) { AIA::SessionStore.validate_name!(bad) }
      assert_equal 1, error.message.lines.size
      assert_includes error.message, 'Invalid session name'
    end
  end

  def test_validate_name_allows_64_characters
    assert_equal 'x' * 64, AIA::SessionStore.validate_name!('x' * 64)
  end

  # --- dir_for ---

  def test_dir_for_defaults_to_sessions_under_aia_dir
    config = OpenStruct.new(sessions: OpenStruct.new(dir: nil), paths: OpenStruct.new(aia_dir: '/tmp/aia-home'))
    assert_equal '/tmp/aia-home/sessions', AIA::SessionStore.dir_for(config)
  end

  def test_dir_for_uses_sessions_dir_and_expands_tilde
    config = OpenStruct.new(sessions: OpenStruct.new(dir: '~/chats'), paths: OpenStruct.new(aia_dir: '/x'))
    assert_equal File.expand_path('~/chats'), AIA::SessionStore.dir_for(config)
  end

  def test_dir_for_without_sessions_section
    config = OpenStruct.new(paths: OpenStruct.new(aia_dir: '/tmp/aia-home'))
    assert_equal '/tmp/aia-home/sessions', AIA::SessionStore.dir_for(config)
  end

  # --- save / load ---

  def test_save_then_load_round_trips
    with_tmpdir do |dir|
      store = AIA::SessionStore.new(dir: File.join(dir, 'sessions'))
      store.save('work', doc)
      assert_equal doc, store.load('work')
      assert store.exist?('work')
    end
  end

  def test_save_creates_private_directory_and_file
    with_tmpdir do |dir|
      sessions = File.join(dir, 'sessions')
      store = AIA::SessionStore.new(dir: sessions)
      store.save('work', doc)
      assert_equal 0o700, File.stat(sessions).mode & 0o777
      assert_equal 0o600, File.stat(store.path_for('work')).mode & 0o777
      assert_equal ['work.json', 'work.json.lock'], Dir.children(sessions).sort
    end
  end

  # #296: a save interrupted by SIGKILL leaves NAME.json.PID.tmp behind.
  def test_save_removes_temp_files_left_by_a_dead_process
    with_tmpdir do |dir|
      sessions = File.join(dir, 'sessions')
      store = AIA::SessionStore.new(dir: sessions)
      store.save('work', doc)
      dead = Process.spawn('true')
      Process.wait(dead)
      orphan = File.join(sessions, "work.json.#{dead}.tmp")
      File.write(orphan, 'partial')

      store.save('work', doc)

      refute File.exist?(orphan), 'temp file of a dead process should be removed'
      assert_equal doc, store.load('work')
    end
  end

  def test_save_keeps_temp_files_of_a_running_process_and_other_sessions
    with_tmpdir do |dir|
      sessions = File.join(dir, 'sessions')
      store = AIA::SessionStore.new(dir: sessions)
      store.save('work', doc)
      live = Process.spawn('sleep', '30')
      begin
        live_temp = File.join(sessions, "work.json.#{live}.tmp")
        other = File.join(sessions, 'other.json.999999.tmp')
        File.write(live_temp, 'in progress')
        File.write(other, 'partial')

        store.save('work', doc)

        assert File.exist?(live_temp), 'temp file of a running process should be kept'
        assert File.exist?(other), 'temp file of another session should be kept'
      ensure
        Process.kill('TERM', live)
        Process.wait(live)
      end
    end
  end

  def test_save_returns_the_new_stamp
    with_tmpdir do |dir|
      store = AIA::SessionStore.new(dir: dir)
      stamp = store.save('work', doc)
      assert_equal store.stamp('work'), stamp
    end
  end

  def test_save_refuses_to_replace_a_file_that_changed_on_disk
    with_tmpdir do |dir|
      store = AIA::SessionStore.new(dir: dir)
      stamp = store.save('work', doc)
      File.write(store.path_for('work'), 'edited by hand, longer than before')
      error = assert_raises(AIA::SessionConflictError) { store.save('work', doc, expected: stamp) }
      assert_includes error.message, 'changed on disk'
      assert_equal 'edited by hand, longer than before', File.read(store.path_for('work'))
    end
  end

  def test_save_with_nil_expected_refuses_an_existing_file
    with_tmpdir do |dir|
      store = AIA::SessionStore.new(dir: dir)
      store.save('work', doc)
      error = assert_raises(AIA::SessionError) { store.save('work', doc, expected: nil) }
      assert_includes error.message, 'already exists'
    end
  end

  def test_save_with_matching_stamp_writes
    with_tmpdir do |dir|
      store = AIA::SessionStore.new(dir: dir)
      stamp = store.save('work', doc)
      store.save('work', doc(updated_at: 'later'), expected: stamp)
      assert_equal 'later', store.load('work')['updated_at']
    end
  end

  def test_failed_write_leaves_no_temp_file
    with_tmpdir do |dir|
      store = AIA::SessionStore.new(dir: dir)
      File.stubs(:rename).raises(Errno::EACCES)
      assert_raises(Errno::EACCES) { store.save('work', doc) }
      assert_equal ['work.json.lock'], Dir.children(dir)
    end
  end

  def test_load_missing_session
    with_tmpdir do |dir|
      error = assert_raises(AIA::SessionError) { AIA::SessionStore.new(dir: dir).load('nope') }
      assert_includes error.message, "No saved session named 'nope'"
    end
  end

  def test_load_corrupt_file_is_a_one_line_error
    with_tmpdir do |dir|
      File.write(File.join(dir, 'bad.json'), "{ not json\n\n more")
      error = assert_raises(AIA::SessionError) { AIA::SessionStore.new(dir: dir).load('bad') }
      assert_includes error.message, 'is not valid JSON'
      assert_equal 1, error.message.lines.size
    end
  end

  def test_load_non_object_json
    with_tmpdir do |dir|
      File.write(File.join(dir, 'list.json'), '[1, 2]')
      error = assert_raises(AIA::SessionError) { AIA::SessionStore.new(dir: dir).load('list') }
      assert_includes error.message, 'not a JSON object'
    end
  end

  def test_load_unknown_schema_version
    with_tmpdir do |dir|
      File.write(File.join(dir, 'future.json'), JSON.generate('schema_version' => 99))
      error = assert_raises(AIA::SessionError) { AIA::SessionStore.new(dir: dir).load('future') }
      assert_includes error.message, 'schema_version 99'
    end
  end

  def test_load_unreadable_file
    with_tmpdir do |dir|
      store = AIA::SessionStore.new(dir: dir)
      store.save('work', doc)
      File.stubs(:read).raises(Errno::EACCES)
      error = assert_raises(AIA::SessionError) { store.load('work') }
      assert_includes error.message, 'Cannot read session file'
    end
  end

  # --- listing ---

  def test_names_ignores_other_files_and_missing_dir
    with_tmpdir do |dir|
      assert_empty AIA::SessionStore.new(dir: File.join(dir, 'none')).names
      File.write(File.join(dir, 'a.json'), '{}')
      File.write(File.join(dir, 'notes.txt'), '')
      File.write(File.join(dir, '.hidden.json'), '{}')
      assert_equal ['a'], AIA::SessionStore.new(dir: dir).names
    end
  end

  def test_summaries_newest_first_with_counts_and_models
    with_tmpdir do |dir|
      store = AIA::SessionStore.new(dir: dir)
      msg = { 'role' => 'user', 'content' => 'hi' }
      robots = { 'Tobor' => { 'model' => 'gpt-4o', 'messages' => [msg, msg] },
                 'Spark' => { 'model' => 'gpt-4o', 'messages' => [msg] } }
      store.save('old', doc(updated_at: '2026-01-01T00:00:00Z'))
      store.save('new', doc(updated_at: '2026-12-01T00:00:00Z', robots: robots))
      summaries = store.summaries
      assert_equal %w[new old], summaries.map(&:name)
      assert_equal 3, summaries.first.message_count
      assert_equal ['gpt-4o'], summaries.first.models
    end
  end

  def test_message_count
    assert_equal 3, AIA::SessionStore.message_count([{ 'messages' => [1, 2] }, { 'messages' => [3] }, {}])
  end

  def test_summaries_list_unreadable_files_with_their_error
    with_tmpdir do |dir|
      File.write(File.join(dir, 'bad.json'), 'nope')
      summary = AIA::SessionStore.new(dir: dir).summaries.first
      assert_equal 'bad', summary.name
      assert_includes summary.error, 'not valid JSON'
    end
  end

  def test_most_recent_skips_unreadable_files
    with_tmpdir do |dir|
      store = AIA::SessionStore.new(dir: dir)
      store.save('good', doc)
      File.write(File.join(dir, 'zzz.json'), 'nope')
      assert_equal 'good', store.most_recent
    end
  end

  def test_most_recent_is_nil_when_empty
    with_tmpdir { |dir| assert_nil AIA::SessionStore.new(dir: dir).most_recent }
  end

  # --- structure ---

  def write_raw(dir, name, data)
    File.write(File.join(dir, "#{name}.json"), JSON.generate({ 'schema_version' => 1 }.merge(data)))
  end

  def assert_bad_shape(data, fragment)
    with_tmpdir do |dir|
      write_raw(dir, 'bad', data)
      store = AIA::SessionStore.new(dir: dir)
      error = assert_raises(AIA::SessionError) { store.load('bad') }
      assert_includes error.message, "has the wrong structure: #{fragment}"
      assert_equal 1, error.message.lines.size
      refute store.summaries.first.readable?
      assert_includes store.summaries.first.reason, fragment
    end
  end

  def test_robots_that_are_not_an_object
    assert_bad_shape({ 'robots' => 'x' }, '"robots" is not an object')
  end

  def test_messages_that_are_not_a_list
    assert_bad_shape({ 'robots' => { 'Tobor' => { 'messages' => 'oops' } } }, 'robot "Tobor": "messages" is not a list')
  end

  def test_a_message_without_a_role
    assert_bad_shape({ 'robots' => { 'Tobor' => { 'messages' => [{ 'content' => 'x' }] } } },
                     'robot "Tobor": message 1 is not an object with a role')
  end

  def test_learnings_that_are_not_strings
    assert_bad_shape({ 'robots' => { 'Tobor' => { 'learnings' => [1] } } }, 'robot "Tobor": "learnings" is not a list of strings')
  end

  def test_checkpoints_of_the_wrong_shape
    assert_bad_shape({ 'robots' => {}, 'checkpoints' => [] }, '"checkpoints" is not an object')
    assert_bad_shape({ 'robots' => {}, 'checkpoints' => { 'a' => { 'messages' => { 'Tobor' => { 'prefix' => -1 } } } } },
                     'checkpoint "a": a prefix that is not a count')
  end

  def test_a_prefix_checkpoint_is_a_valid_shape
    data = { 'robots' => {}, 'checkpoints' => { 'a' => { 'messages' => { 'Tobor' => { 'prefix' => 2 } } } } }
    assert_nil AIA::SessionShape.problem(data)
  end

  def test_a_file_that_is_not_utf8_is_unreadable
    with_tmpdir do |dir|
      File.binwrite(File.join(dir, 'bin.json'), "{\"x\":\"\xFF\"}")
      error = assert_raises(AIA::SessionError) { AIA::SessionStore.new(dir: dir).load('bin') }
      assert_equal 1, error.message.lines.size
    end
  end

  # --- ordering ---

  def test_summaries_sort_by_time_not_by_text
    with_tmpdir do |dir|
      store = AIA::SessionStore.new(dir: dir)
      # the night clocks went back: 01:30 EDT is 05:30 UTC, 01:15 EST is 06:15 UTC
      store.save('before', doc(updated_at: '2026-11-01T01:30:00-04:00'))
      store.save('after', doc(updated_at: '2026-11-01T01:15:00-05:00'))
      assert_equal %w[after before], store.summaries.map(&:name)
      assert_equal Time.utc(2026, 11, 1, 6, 15), store.summaries.first.updated_at
    end
  end

  def test_a_garbage_updated_at_falls_back_to_the_file_time
    with_tmpdir do |dir|
      store = AIA::SessionStore.new(dir: dir)
      store.save('garbage', doc(updated_at: 'zzz'))
      File.utime(Time.utc(2020, 1, 1), Time.utc(2020, 1, 1), store.path_for('garbage'))
      store.save('real', doc(updated_at: '2026-01-01T00:00:00Z'))
      assert_equal %w[real garbage], store.summaries.map(&:name)
      assert_equal Time.utc(2020, 1, 1), store.summaries.last.updated_at
    end
  end

  def test_same_time_ties_break_by_name
    with_tmpdir do |dir|
      store = AIA::SessionStore.new(dir: dir)
      %w[b a c].each { store.save(it, doc) }
      assert_equal %w[a b c], store.summaries.map(&:name)
    end
  end

  def test_most_recent_says_when_it_skips_a_newer_unreadable_file
    with_tmpdir do |dir|
      store = AIA::SessionStore.new(dir: dir)
      store.save('good', doc(updated_at: '2026-01-01T00:00:00Z'))
      write_raw(dir, 'future', { 'schema_version' => 2 })
      notes = []
      assert_equal 'good', store.most_recent(notify: ->(line) { notes << line })
      assert_equal 1, notes.size
      assert_match(/\ANote: skipped 1 newer session file\(s\) that could not be read: future \(.*schema_version 2/, notes.first)
    end
  end

  def test_most_recent_says_nothing_when_the_newest_is_readable
    with_tmpdir do |dir|
      store = AIA::SessionStore.new(dir: dir)
      File.write(File.join(dir, 'old.json'), 'nope')
      File.utime(Time.utc(2020, 1, 1), Time.utc(2020, 1, 1), File.join(dir, 'old.json'))
      store.save('good', doc)
      notes = []
      store.most_recent(notify: ->(line) { notes << line })
      assert_empty notes
    end
  end

  def test_summary_is_structured
    with_tmpdir do |dir|
      store = AIA::SessionStore.new(dir: dir)
      store.save('work', doc.merge('aia_version' => '9.9.9'))
      summary = store.summaries.first
      assert summary.readable?
      assert_nil summary.reason
      assert_equal store.path_for('work'), summary.path
      assert_equal '9.9.9', summary.aia_version
      assert_kind_of Time, summary.updated_at
    end
  end

  # --- file safety ---

  def test_save_checks_and_writes_inside_the_lock
    with_tmpdir do |dir|
      store = AIA::SessionStore.new(dir: dir)
      AIA::PrivateFile.expects(:locked).with(store.path_for('work')) # the block is not run
      store.save('work', doc)
      refute store.exist?('work')
    end
  end

  def test_own_directory_is_kept_private
    with_tmpdir do |dir|
      sessions = File.join(dir, 'sessions')
      Dir.mkdir(sessions)
      File.chmod(0o755, sessions)
      AIA::SessionStore.new(dir: sessions).save('work', doc)
      assert_equal 0o700, File.stat(sessions).mode & 0o777
    end
  end

  def test_a_user_named_directory_is_left_alone
    with_tmpdir do |dir|
      sessions = File.join(dir, 'mine')
      Dir.mkdir(sessions)
      File.chmod(0o755, sessions)
      AIA::SessionStore.new(dir: sessions, own_dir: false).save('work', doc)
      assert_equal 0o755, File.stat(sessions).mode & 0o777
    end
  end

  def test_for_marks_only_the_default_directory_as_its_own
    custom = OpenStruct.new(sessions: OpenStruct.new(dir: '/tmp/x'), paths: OpenStruct.new(aia_dir: '/a'))
    default = OpenStruct.new(sessions: OpenStruct.new(dir: nil), paths: OpenStruct.new(aia_dir: '/a'))
    refute AIA::SessionStore.for(custom).instance_variable_get(:@own_dir)
    assert AIA::SessionStore.for(default).instance_variable_get(:@own_dir)
    assert_equal '/a/sessions', AIA::SessionStore.for(default).dir
  end
end
