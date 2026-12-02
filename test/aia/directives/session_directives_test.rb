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
      assert_empty store.load('fresh')['robots']['Tobor']['messages']
    end
  end

  def test_new_without_an_active_session_starts_saving_in_the_configured_dir
    with_tmpdir do |dir|
      AIA.stubs(:config).returns(OpenStruct.new(sessions: OpenStruct.new(dir: dir)))
      result = @instance.new(['first'])

      assert_equal "Started new session 'first' (#{File.join(dir, 'first.json')}).", result
      assert File.exist?(File.join(dir, 'first.json'))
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
end
