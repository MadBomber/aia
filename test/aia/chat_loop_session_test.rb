# frozen_string_literal: true

# test/aia/chat_loop_session_test.rb
#
# ChatLoop saves the conversation after the initial context and after every
# turn or directive, but only while a session is active.

require_relative '../test_helper'
require_relative 'support/session_doubles'

class ChatLoopSessionTest < Minitest::Test
  include SessionDoubles

  def setup
    super
    AIA::SessionRecorder.current = nil
    @chief = build_robot
    @crew  = build_crew(@chief)

    @ui = stub_everything('ui_presenter')
    @directive_processor = stub('directive_processor', directive?: false)
    AIA::StreamingRunner.stubs(:new).returns(stub('streaming_runner'))
    AIA::MentionRouter.stubs(:new).returns(stub('mention_router', handle: false))
    AIA::SpecialModeHandler.stubs(:new).returns(stub('special_mode_handler', handle: false))
    AIA::ToolFilterStrategy.stubs(:new).returns(stub('tool_filter_strategy', resolve: nil))

    @config = OpenStruct.new(flags: OpenStruct.new(tokens: false), output: OpenStruct.new(file: nil), context_files: [])
    AIA.stubs(:config).returns(@config)
    AIA.stubs(:client).returns(@crew)
    Signal.stubs(:trap)

    @chat_loop = AIA::ChatLoop.new(@crew, @ui, @directive_processor, filters: {})
    # A turn adds a question and an answer, as a real chief turn would.
    @chat_loop.stubs(:execute_and_present).with do |prompt, _robot|
      @chief.messages << RubyLLM::Message.new(role: :user, content: prompt)
      @chief.messages << RubyLLM::Message.new(role: :assistant, content: "answer to #{prompt}")
    end
  end

  def teardown
    AIA::SessionRecorder.current = nil
    super
  end

  def chat(*inputs)
    @ui.stubs(:ask_question).returns(*inputs, '')
    @chat_loop.start
  end

  def test_without_a_session_nothing_is_written
    with_tmpdir do |dir|
      @config.sessions = OpenStruct.new(dir: dir)
      AIA::SessionStore.any_instance.expects(:save).never
      File.expects(:rename).never

      chat('hello', 'how are you?')

      assert_equal 5, @chief.messages.size
      assert_empty Dir.children(dir)
    end
  end

  def test_with_a_session_every_turn_is_saved
    with_tmpdir do |dir|
      store = AIA::SessionStore.new(dir: dir)
      AIA::SessionRecorder.current = AIA::SessionRecorder.new(name: 'work', store: store, checkpoints: -> {})

      chat('hello', 'how are you?')

      contents = store.load('work')['robots']['Tobor']['messages'].map { it['content'] }
      assert_equal ['hello', 'answer to hello', 'how are you?', 'answer to how are you?'], contents
    end
  end

  def test_saves_once_before_the_first_turn_and_after_each_input
    recorder = mock('recorder')
    recorder.expects(:save).with(@crew).times(3)
    AIA::SessionRecorder.current = recorder

    chat('hello', '/unknown')
  end

  def test_a_directive_that_changes_state_is_saved_without_a_turn
    @directive_processor.stubs(:directive?).returns(true)
    @chat_loop.stubs(:process_directive).with { @chief.messages.pop(2) || true }.returns(nil)
    recorder = mock('recorder')
    sizes = []
    recorder.stubs(:save).with { sizes << @chief.messages.size }
    AIA::SessionRecorder.current = recorder

    chat('hello', '/restore')
    assert_equal [1, 3, 1], sizes
  end

  def test_a_directive_that_returns_a_prompt_saves_once_after_the_turn
    @directive_processor.stubs(:directive?).returns(true)
    @chat_loop.stubs(:process_directive).returns('included text')
    recorder = mock('recorder')
    recorder.expects(:save).twice
    AIA::SessionRecorder.current = recorder

    chat('/include notes.md')
  end

  def test_a_failed_save_does_not_end_the_chat
    recorder = AIA::SessionRecorder.new(name: 'work', store: AIA::SessionStore.new(dir: '/unused'),
                                        checkpoints: -> {}, warn_io: StringIO.new)
    AIA::SessionStore.any_instance.stubs(:save).raises(Errno::EACCES)
    AIA::SessionRecorder.current = recorder

    chat('hello', 'again')
    assert_equal 5, @chief.messages.size
  end
end
