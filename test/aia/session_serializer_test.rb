# frozen_string_literal: true

# test/aia/session_serializer_test.rb

require_relative '../test_helper'
require_relative 'support/session_doubles'

class SessionSerializerTest < Minitest::Test
  include SessionDoubles

  S = AIA::SessionSerializer

  # Through JSON text and back, as the store does.
  def round_trip(msg)
    S.message_from_h(JSON.parse(JSON.generate(S.message_to_h(msg))))
  end

  def test_every_message_kind_round_trips_through_json
    tool_conversation.each do |msg|
      back = round_trip(msg)
      assert_equal JSON.parse(JSON.generate(msg.to_h)), JSON.parse(JSON.generate(back.to_h)), msg.role.to_s
    end
  end

  def test_tool_call_survives_with_id_name_and_arguments
    back = round_trip(tool_conversation[1])
    call = back.tool_calls['call_1']
    assert back.tool_call?
    assert_equal 'ls', call.name
    assert_equal({ 'path' => '.' }, call.arguments)
  end

  def test_tool_result_survives_with_its_call_id
    back = round_trip(tool_conversation[2])
    assert back.tool_result?
    assert_equal 'call_1', back.tool_call_id
  end

  def test_thinking_tokens_and_finish_reason_survive
    back = round_trip(tool_conversation[1])
    assert_equal 'I should list them', back.thinking.text
    assert_equal 'sig', back.thinking.signature
    assert_equal 12, back.tokens.input
    assert_equal :tool_calls, back.finish_reason
  end

  def test_message_to_h_has_string_keys
    assert(S.message_to_h(tool_conversation.first).keys.all?(String))
  end

  def test_path_attachment_is_kept_and_io_attachment_dropped
    with_tmpdir do |dir|
      path = File.join(dir, 'notes.txt')
      File.write(path, 'hello')
      msg = RubyLLM::Message.new(role: :user, content: 'see file', attachments: [path])
      sources = S.message_to_h(msg)['attachments'].map { it['source'] }
      assert_equal [path], sources

      io_msg = RubyLLM::Message.new(role: :user, content: 'see io', attachments: [StringIO.new('x')])
      refute S.message_to_h(io_msg).key?('attachments')
    end
  end

  def test_attachment_to_h_converts_pathname
    assert_equal({ source: '/tmp/a.png' }, S.attachment_to_h({ source: Pathname.new('/tmp/a.png') }))
    assert_nil S.attachment_to_h({ source: StringIO.new('x') })
  end

  def test_attachment_available_for_urls_and_existing_files
    assert S.attachment_available?({ 'source' => 'https://example.com/a.png' })
    assert S.attachment_available?({ source: __FILE__ })
    refute S.attachment_available?({ 'source' => '/no/such/file.png' })
  end

  def test_message_from_h_drops_attachments_whose_file_is_gone
    msg = S.message_from_h('role' => 'user', 'content' => 'x', 'attachments' => [{ 'source' => '/no/such/file' }])
    assert_empty msg.attachments
  end

  def test_conversation_to_a_leaves_out_system_messages
    messages = [RubyLLM::Message.new(role: :system, content: 'sys'), *tool_conversation]
    roles = S.conversation_to_a(messages).map { it['role'] }
    assert_equal %w[user assistant tool assistant], roles
  end

  def test_messages_from_a_keeps_everything_when_model_unchanged
    hashes = S.conversation_to_a(tool_conversation)
    assert_equal %i[user assistant tool assistant], S.messages_from_a(hashes).map(&:role)
  end

  def test_messages_from_a_never_restores_a_system_message
    hashes = [{ 'role' => 'system', 'content' => 'old' }, { 'role' => 'user', 'content' => 'hi' }]
    assert_equal %i[user], S.messages_from_a(hashes).map(&:role)
  end

  def test_messages_from_a_text_only_drops_tool_traffic_and_metadata
    restored = S.messages_from_a(S.conversation_to_a(tool_conversation), text_only: true)
    assert_equal %i[user assistant], restored.map(&:role)
    assert_equal 'There is one file: a.rb', restored.last.content
    assert_nil restored.last.model
    assert_nil restored.last.finish_reason
  end

  def test_text_turn
    user, call, result, answer = tool_conversation
    assert S.text_turn?(user)
    refute S.text_turn?(call)
    refute S.text_turn?(result)
    assert S.text_turn?(answer)
    refute S.text_turn?(RubyLLM::Message.new(role: :assistant, content: '  '))
  end

  def test_robot_entry_for_roster_robot_and_recruit
    robot = converse(build_robot(name: 'Ada', system_prompt: 'You review code.'))
    entry = S.robot_entry(robot)
    assert_equal 'gpt-4o-mini', entry['model']
    refute entry['recruit']
    refute entry.key?('system_prompt')
    assert_equal 4, entry['messages'].size

    recruit = S.robot_entry(robot, recruit: true)
    assert recruit['recruit']
    assert_equal 'You review code.', recruit['system_prompt']
  end

  def test_messages_from_a_strips_the_learnings_block
    hashes = [{ 'role' => 'user', 'content' => "#{AIA::LearningsBlock::HEADER}- Use metric.\n\nHow far is Lyon?" },
              { 'role' => 'assistant', 'content' => 'About 460 km.' }]
    assert_equal ['How far is Lyon?', 'About 460 km.'], S.messages_from_a(hashes).map(&:content)
    assert_equal ['How far is Lyon?', 'About 460 km.'], S.messages_from_a(hashes, text_only: true).map(&:content)
  end

  def test_robot_entry_keeps_only_session_learnings
    robot = build_robot
    AIA::LearningRecorder.quietly { %w[stored-one session-one].each { robot.learn(it) } }
    assert_equal ['session-one'], S.robot_entry(robot, stored: ['stored-one'])['learnings']
    assert_equal %w[stored-one session-one], S.robot_entry(robot)['learnings']
  end

  def test_session_learnings_are_normalized_before_comparing
    robot = Object.new
    def robot.learnings = ["Two\n\nlines  ", 'Stored one', "Two\nlines"]
    assert_equal ["Two\nlines"], S.session_learnings(robot, ["Stored one\n\n"])
  end

  def test_session_learnings_for_a_robot_without_learnings
    assert_empty S.session_learnings(Object.new, [])
  end

  def test_parse_time
    assert_equal Time.utc(2026, 1, 2), S.parse_time('2026-01-02T00:00:00Z')
    assert_nil S.parse_time(nil)
    assert_nil S.parse_time('yesterday')
  end

  # --- review fixes ---

  def test_a_message_without_content_round_trips
    msg = RubyLLM::Message.new(role: :assistant, content: nil, thinking: RubyLLM::Thinking.build(text: 't', signature: 's'))
    hash = S.message_to_h(msg)
    assert hash.key?('content')
    copy = round_trip(msg)
    assert_nil copy.content
    assert_equal 's', copy.thinking.signature
  end

  def test_message_from_h_supplies_a_missing_content
    assert_nil S.message_from_h({ 'role' => 'assistant' }).content
  end

  def test_url_attachment_is_kept
    msg = RubyLLM::Message.new(role: :user, content: 'look', attachments: ['https://example.com/a.png'])
    saved = S.message_to_h(msg)['attachments']
    assert_equal(['https://example.com/a.png'], saved.map { it['source'] })
    assert_equal(['https://example.com/a.png'], round_trip(msg).attachments.map { it.source.to_s })
  end

  def test_attachment_to_h_converts_a_uri
    assert_equal 'https://example.com/x', S.attachment_to_h({ source: URI('https://example.com/x') })[:source]
  end

  def test_scrub_text_transcodes_valid_text_in_another_encoding
    latin = 'café'.encode(Encoding::ISO_8859_1)
    assert_equal "\xE9".b, latin.b[-1]
    assert_equal 'café', S.scrub_text(latin)
    assert_equal Encoding::UTF_8, S.scrub_text(latin).encoding
  end

  def test_scrub_text_scrubs_invalid_text_in_another_encoding
    sjis = "a\x81".dup.force_encoding(Encoding::Shift_JIS)
    assert_equal "a�", S.scrub_text(sjis)
  end

  def test_scrub_text_keeps_valid_utf8_sequences_of_a_binary_string
    assert_equal "é�", S.scrub_text("é\xFF".b)
  end

  def test_invalid_utf8_is_replaced_in_the_saved_copy
    binary = "ok \xFF\xFE done".b
    msg = RubyLLM::Message.new(role: :tool, content: binary.dup.force_encoding('UTF-8'), tool_call_id: 'c1')
    saved = S.message_to_h(msg)
    assert saved['content'].valid_encoding?
    assert_equal "ok �� done", saved['content']
    JSON.generate(saved)
  end

  def test_scrub_text_of_a_binary_string
    assert_equal "a�", S.scrub_text("a\xFF".b)
    text = 'plain'
    assert_same text, S.scrub_text(text)
  end

  def test_json_ready
    time = Time.utc(2026, 1, 1)
    assert_equal({ 'a' => ['b', 1, 2.5, true, nil, time.to_s], 'c' => { 'd' => 'e' } },
                 S.json_ready({ a: [:b, 1, 2.5, true, nil, time], c: { d: 'e' } }))
  end

  def test_messages_from_a_text_only_alternates
    hashes = [{ 'role' => 'user', 'content' => 'list files' },
              { 'role' => 'assistant', 'content' => '', 'tool_calls' => { 'c' => { 'id' => 'c', 'name' => 'ls', 'arguments' => {} } } },
              { 'role' => 'tool', 'content' => 'a.rb', 'tool_call_id' => 'c' },
              { 'role' => 'user', 'content' => 'thanks' },
              { 'role' => 'assistant', 'content' => 'welcome' }]
    restored = S.messages_from_a(hashes, text_only: true)
    assert_equal([%i[user thanks], %i[assistant welcome]], restored.map { [it.role, it.content.to_sym] })
  end
end
