# frozen_string_literal: true

# test/aia/session_options_test.rb

require_relative '../test_helper'
require_relative 'support/session_doubles'

class SessionOptionsTest < Minitest::Test
  include SessionDoubles

  O = AIA::SessionOptions
  MESSAGE = { 'role' => 'user', 'content' => 'hi' }.freeze

  def config_for(dir, chat: true, **runtime)
    OpenStruct.new(sessions: OpenStruct.new(dir: dir), paths: OpenStruct.new(aia_dir: '/unused'),
                   flags: OpenStruct.new(chat: chat), session_name: nil, resume_session: nil, **runtime)
  end

  def save(dir, name, updated_at, model: 'gpt-4o')
    AIA::SessionStore.new(dir: dir).save(name, {
      'schema_version' => 1, 'updated_at' => updated_at,
      'robots' => { 'Tobor' => { 'model' => model, 'messages' => [MESSAGE, MESSAGE] } }
    })
  end

  # --- prepare! ---

  def test_prepare_does_nothing_without_session_options
    config = config_for('/unused', chat: false)
    assert_nil O.prepare!(config)
    assert_nil config.session_name
  end

  def test_prepare_ignores_configs_without_session_attributes
    assert_nil O.prepare!(Object.new)
  end

  def test_session_needs_chat
    error = assert_raises(AIA::SessionError) { O.prepare!(config_for('/unused', chat: false, session_name: 'work')) }
    assert_equal '--session and --resume continue a chat; add --chat', error.message
  end

  def test_resume_needs_chat
    assert_raises(AIA::SessionError) { O.prepare!(config_for('/unused', chat: false, resume_session: true)) }
  end

  def test_session_and_resume_together_is_an_error
    error = assert_raises(AIA::SessionError) do
      O.prepare!(config_for('/unused', session_name: 'work', resume_session: true))
    end
    assert_includes error.message, 'not both'
  end

  def test_session_name_is_validated
    assert_raises(AIA::SessionError) { O.prepare!(config_for('/unused', session_name: '../x')) }
  end

  def test_valid_session_name_is_kept
    config = config_for('/unused', session_name: 'work')
    O.prepare!(config)
    assert_equal 'work', config.session_name
  end

  def test_resume_picks_the_most_recently_updated_session
    with_tmpdir do |dir|
      save(dir, 'older', '2026-01-01T00:00:00Z')
      save(dir, 'newer', '2026-06-01T00:00:00Z')
      config = config_for(dir, resume_session: true)
      O.prepare!(config)
      assert_equal 'newer', config.session_name
    end
  end

  def test_resume_says_on_stderr_when_it_skips_a_newer_unreadable_file
    with_tmpdir do |dir|
      save(dir, 'older', '2026-01-01T00:00:00Z')
      File.write(File.join(dir, 'broken.json'), 'nope')
      config = config_for(dir, resume_session: true)
      out, err = capture_io { O.prepare!(config) }
      assert_equal 'older', config.session_name
      assert_empty out
      assert_match(/\ANote: skipped 1 newer session file\(s\) that could not be read: broken/, err)
    end
  end

  def test_resume_with_nothing_saved
    with_tmpdir do |dir|
      error = assert_raises(AIA::SessionError) { O.prepare!(config_for(dir, resume_session: true)) }
      assert_equal "No saved session to resume in #{dir}", error.message
    end
  end

  # --- --list-sessions ---

  def test_handle_list_is_skipped_unless_asked
    assert_nil O.handle_list(config_for('/unused'), StringIO.new)
  end

  def test_handle_list_prints_a_table_and_exits
    with_tmpdir do |dir|
      save(dir, 'work', '2026-06-01T12:00:00Z')
      File.write(File.join(dir, 'broken.json'), 'nope')
      io = StringIO.new
      assert_equal :early_exit, O.handle_list(config_for(dir, list_sessions: true), io)

      lines = io.string.lines
      assert_match(/\ANAME\s+UPDATED\s+MESSAGES\s+MODELS/, lines[0])
      assert_match(/\Abroken\s+\(unreadable: .*not valid JSON/, lines[1]) # its mtime (now) is newer
      assert_match(/\Awork\s+\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\s+2\s+gpt-4o/, lines[2])
    end
  end

  def test_listing_when_empty
    assert_equal 'No saved sessions in /x', O.listing([], '/x')
  end
end
