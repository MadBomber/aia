# frozen_string_literal: true

# test/aia/nil_content_message_test.rb
#
# An assistant reply without text (reasoning only, or cut off while
# thinking) has content nil. Message#to_h leaves nil values out, and
# Message.new requires :content, so copying such a message through #to_h
# raised KeyError: /checkpoint and /compact crashed, and a saved session
# holding one could not be resumed. MessageCopy always supplies :content.

require_relative '../test_helper'
require_relative '../../lib/aia'
require_relative 'compaction_fixtures'
require_relative 'support/session_doubles'

class NilContentMessageTest < Minitest::Test
  include CompactionFixtures
  include SessionDoubles

  def setup
    @directives = AIA::ContextDirectives.new
    AIA::ContextDirectives.stubs(:instance).returns(@directives)
    $stdout.stubs(:puts)
  end

  def thinking_only
    RubyLLM::Message.new(role: :assistant, content: nil,
                         thinking: RubyLLM::Thinking.build(text: 'hmm', signature: 'sig'), finish_reason: :length)
  end

  def robot_with_thinking_only
    robot.tap { it.chat.add_message(thinking_only) }
  end

  def test_message_to_h_on_its_own_loses_the_content_key
    refute thinking_only.to_h.key?(:content)
    assert_raises(KeyError) { RubyLLM::Message.new(thinking_only.to_h) }
  end

  def test_message_copy_keeps_a_missing_content
    copy = AIA::MessageCopy.copy(thinking_only)
    assert_nil copy.content
    assert_equal 'sig', copy.thinking.signature
  end

  def test_checkpoint_and_restore
    tobor = robot_with_thinking_only
    AIA.stubs(:client).returns(tobor)

    @directives.checkpoint(['before'])
    tobor.chat.add_message(RubyLLM::Message.new(role: :user, content: 'more'))
    @directives.restore(['before'])

    assert_nil tobor.messages.last.content
    assert_equal 'sig', tobor.messages.last.thinking.signature
  end

  def test_compact
    tobor = robot_with_thinking_only
    AIA.stubs(:client).returns(tobor)
    AIA::CompactionSummarizer.stubs(:build).returns(nil)

    report = @directives.compact([])

    assert_includes report, 'Compacted the conversation'
    assert @directives.checkpoint_store.key?('pre-compact')
  end

  def test_save_and_resume
    with_tmpdir do |dir|
      store = AIA::SessionStore.new(dir: dir)
      AIA::SessionRecorder.new(name: 'work', store: store, checkpoints: -> { @directives }).save(robot_with_thinking_only)

      fresh = robot(turns: [])
      AIA::SessionRecorder.new(name: 'work', store: store, checkpoints: -> { @directives }).resume(fresh, store.load('work'))

      assert_nil fresh.messages.last.content
      assert_equal :assistant, fresh.messages.last.role
      assert_equal 'sig', fresh.messages.last.thinking.signature
    end
  end
end
