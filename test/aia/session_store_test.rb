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
      assert_equal ['work.json'], Dir.children(sessions)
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
      error = assert_raises(AIA::SessionError) { store.save('work', doc, expected: stamp) }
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
      assert_empty Dir.children(dir)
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
      robots = { 'Tobor' => { 'model' => 'gpt-4o', 'messages' => [{}, {}] },
                 'Spark' => { 'model' => 'gpt-4o', 'messages' => [{}] } }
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
end
