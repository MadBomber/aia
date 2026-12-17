# frozen_string_literal: true

# test/aia/directives/session_directives_test.rb

require_relative '../../test_helper'
require_relative '../support/session_doubles'

class SessionDirectivesTest < Minitest::Test
  include SessionDoubles

  def setup
    super
    AIA::SessionRecorder.current = nil
    @instance   = AIA::SessionDirectives.new
    @directives = AIA::ContextDirectives.new
    AIA::ContextDirectives.stubs(:instance).returns(@directives)
    @chief = converse(build_robot)
    @crew  = build_crew(@chief)
    AIA.stubs(:client).returns(@crew)
  end

  def teardown
    AIA::SessionRecorder.current = nil
    super
  end

  def recorder_in(dir, name = 'work')
    AIA::SessionRecorder.new(name: name, store: AIA::SessionStore.new(dir: dir))
  end

  def test_both_directives_are_state_setting
    assert_includes AIA::SessionDirectives.state_setting_methods, 'session'
    assert_includes AIA::SessionDirectives.state_setting_methods, 'new'
  end

  # --- /session ---

  def test_session_without_an_active_session
    assert_equal AIA::SessionDirectives::NO_SESSION, @instance.session([])
  end

  def test_session_reports_name_file_counts_checkpoints_and_last_save
    with_tmpdir do |dir|
      recorder = recorder_in(dir)
      AIA::SessionRecorder.current = recorder
      report = @instance.session([])
      assert_includes report, 'Last saved: not yet'

      recorder.save(@crew)
      @directives.checkpoint_store['a'] = { position: 1 }
      report = @instance.session([])

      assert_includes report, 'Session: work'
      assert_includes report, "File: #{File.join(dir, 'work.json')}"
      assert_includes report, '  Tobor: 4'
      assert_includes report, 'Checkpoints: 1'
      assert_match(/Last saved: \d{4}-\d\d-\d\d \d\d:\d\d:\d\d/, report)
    end
  end

  def test_robot_counts_without_a_client
    assert_equal({}, @instance.robot_counts(nil))
  end

  # --- /new ---

  def test_new_starts_a_fresh_saved_session_and_keeps_the_old_file
    with_tmpdir do |dir|
      old = recorder_in(dir, 'old')
      old.save(@crew)
      AIA::SessionRecorder.current = old

      result = @instance.new(['fresh'])

      assert_equal "Started new session 'fresh' (#{File.join(dir, 'fresh.json')}). Session 'old' is kept.", result
      assert_equal 'fresh', AIA::SessionRecorder.current.name
      assert_equal %i[system], @chief.messages.map(&:role)
      store = AIA::SessionStore.new(dir: dir)
      assert_equal 4, store.load('old')['robots']['Tobor']['messages'].size
      refute store.exist?('fresh'), 'the first save is the post-directive save in ChatLoop'
      AIA::SessionRecorder.current.save(@crew)
      assert_empty store.load('fresh')['robots']['Tobor']['messages']
    end
  end

  def test_new_session_message_names_robots_left_in_the_previous_file
    previous = AIA::SessionRecorder.new(name: 'old', store: AIA::SessionStore.new(dir: '/unused'))
    message  = @instance.new_session_message('fresh', '/x/fresh.json', previous, %w[Ada Spark])
    assert_equal "Started new session 'fresh' (/x/fresh.json). Session 'old' is kept. " \
                 "Its saved robots that were not restored (Ada, Spark) stay there, not in 'fresh'.", message
  end

  def test_kept_names_without_a_recorder
    assert_empty @instance.kept_names(nil)
  end

  def test_new_reports_kept_robots_of_the_previous_session
    with_tmpdir do |dir|
      old = recorder_in(dir, 'old')
      old.instance_variable_set(:@kept, AIA::SessionKept.new({ 'Ada' => { 'messages' => [] } }))
      AIA::SessionRecorder.current = old
      assert_includes @instance.new(['fresh']), 'not restored (Ada) stay there'
    end
  end

  def test_new_without_an_active_session_starts_saving_in_the_configured_dir
    with_tmpdir do |dir|
      AIA.stubs(:config).returns(OpenStruct.new(sessions: OpenStruct.new(dir: dir)))
      result = @instance.new(['first'])

      assert_equal "Started new session 'first' (#{File.join(dir, 'first.json')}).", result
      assert_equal File.join(dir, 'first.json'), AIA::SessionRecorder.current.path
    end
  end

  def test_new_without_a_name_uses_a_timestamp
    with_tmpdir do |dir|
      AIA::SessionRecorder.current = recorder_in(dir)
      @instance.new([])
      assert_match(/\A\d{8}-\d{6}\z/, AIA::SessionRecorder.current.name)
    end
  end

  def test_default_session_name
    assert_equal '20261201-093005', @instance.default_session_name(Time.new(2026, 12, 1, 9, 30, 5))
  end

  def test_new_refuses_an_existing_session_name
    with_tmpdir do |dir|
      recorder_in(dir, 'taken').save(@crew)
      AIA::SessionRecorder.current = recorder_in(dir)

      result = @instance.new(['taken'])

      assert_includes result, "A session named 'taken' already exists"
      assert_equal 'work', AIA::SessionRecorder.current.name
      assert_equal 5, @chief.messages.size
    end
  end

  def test_new_rejects_a_bad_name
    with_tmpdir do |dir|
      AIA::SessionRecorder.current = recorder_in(dir)
      assert_match(/\AError: Invalid session name/, @instance.new(['../x']))
      assert_equal 5, @chief.messages.size
    end
  end

  # --- /session save NAME ---

  def test_session_save_keeps_the_conversation_under_a_new_name
    with_tmpdir do |dir|
      old = recorder_in(dir, 'old')
      old.save(@crew)
      AIA::SessionRecorder.current = old

      result = @instance.session(%w[save copy])

      assert_equal "Saved this conversation as session 'copy' (#{File.join(dir, 'copy.json')}); it is saved there from now on.", result
      assert_equal 'copy', AIA::SessionRecorder.current.name
      assert_equal 5, @chief.messages.size
      assert_equal 4, AIA::SessionStore.new(dir: dir).load('copy')['robots']['Tobor']['messages'].size
    end
  end

  def test_session_save_after_a_conflict_saves_what_the_stale_session_could_not
    with_tmpdir do |dir|
      store = AIA::SessionStore.new(dir: dir)
      old = AIA::SessionRecorder.new(name: 'old', store: store, warn_io: StringIO.new)
      old.save(@crew)
      File.write(store.path_for('old'), File.read(store.path_for('old')) + ' ')
      AIA::SessionRecorder.current = old
      refute old.save(@crew)

      assert_includes @instance.session([]), 'NOT SAVED: the last 1 save(s) failed'
      @instance.session(%w[save rescued])
      assert_equal 4, store.load('rescued')['robots']['Tobor']['messages'].size
      assert AIA::SessionRecorder.current.save(@crew)
    end
  end

  def test_session_save_without_an_active_session_starts_one
    with_tmpdir do |dir|
      AIA.stubs(:config).returns(OpenStruct.new(sessions: OpenStruct.new(dir: dir)))
      @instance.session(%w[save first])
      assert_equal 'first', AIA::SessionRecorder.current.name
      assert_equal 4, AIA::SessionStore.new(dir: dir).load('first')['robots']['Tobor']['messages'].size
    end
  end

  def test_session_save_refuses_an_existing_name
    with_tmpdir do |dir|
      recorder_in(dir, 'taken').save(@crew)
      AIA::SessionRecorder.current = recorder_in(dir)
      assert_includes @instance.session(%w[save taken]), "A session named 'taken' already exists"
      assert_equal 'work', AIA::SessionRecorder.current.name
    end
  end

  def test_session_save_reports_a_write_failure
    with_tmpdir do |dir|
      AIA::SessionRecorder.current = recorder_in(dir)
      AIA::SessionStore.any_instance.stubs(:save).raises(Errno::ENOSPC)
      assert_match(/\AError: could not save session 'copy': No space left/, @instance.session(%w[save copy]))
      assert_equal 'work', AIA::SessionRecorder.current.name
    end
  end

  def test_session_report_names_kept_robots
    with_tmpdir do |dir|
      kept = AIA::SessionKept.new({ 'Spark' => {} })
      AIA::SessionRecorder.current = AIA::SessionRecorder.new(name: 'work', store: AIA::SessionStore.new(dir: dir), kept: kept)
      assert_includes @instance.session([]), 'Not restored (kept in the file as saved): Spark'
    end
  end
end
