# frozen_string_literal: true

# test/aia/streaming_runner_test.rb

require_relative '../test_helper'
require_relative '../../lib/aia/streaming_runner'

class StreamingRunnerTest < Minitest::Test
  def setup
    @result = mock('result')

    # Stub TTY::Spinner BEFORE creating the runner because the constructor
    # calls TTY::Spinner.new immediately in initialize.
    @spinner = mock('spinner')
    @spinner.stubs(:reset)
    @spinner.stubs(:update)
    @spinner.stubs(:auto_spin)
    @spinner.stubs(:stop)
    TTY::Spinner.stubs(:new).returns(@spinner)

    @runner = AIA::StreamingRunner.new
  end

  def test_run_returns_three_element_array
    robot = build_non_network_robot
    robot.stubs(:run).returns(@result)
    out = @runner.run(robot, "hello")
    assert_equal 3, out.size
  end

  def test_run_returns_result_as_first_element
    robot = build_non_network_robot
    robot.stubs(:run).returns(@result)
    result, _content, _elapsed = @runner.run(robot, "hello")
    assert_same @result, result
  end

  def test_run_returns_nil_content_when_no_streaming_chunks
    robot = build_non_network_robot
    robot.stubs(:run).returns(@result)  # no yield — nothing streamed
    _result, content, _elapsed = @runner.run(robot, "hello")
    assert_nil content
  end

  def test_run_returns_elapsed_as_float
    robot = build_non_network_robot
    robot.stubs(:run).returns(@result)
    _result, _content, elapsed = @runner.run(robot, "hello")
    assert_kind_of Float, elapsed
    assert elapsed >= 0.0
  end

  def test_run_uses_inherit_when_tools_nil
    robot = build_non_network_robot
    robot.expects(:run).with("hello", mcp: :inherit, tools: :inherit).returns(@result)
    @runner.run(robot, "hello", tools: nil)
  end

  def test_run_uses_none_when_tools_empty_array
    # An empty list means the filter ran and found nothing relevant — send NO
    # tools, rather than coercing to :inherit (the whole build-time set).
    robot = build_non_network_robot
    robot.expects(:run).with("hello", mcp: :inherit, tools: :none).returns(@result)
    @runner.run(robot, "hello", tools: [])
  end

  def test_run_caps_inherit_when_robot_tool_count_exceeds_limit
    robot = build_non_network_robot
    robot.stubs(:local_tools).returns(make_tools(191))
    robot.stubs(:mcp_tools).returns([])
    expected = (1..128).map { |i| "tool_#{i}" }
    robot.expects(:run).with("hello", mcp: :inherit, tools: expected).returns(@result)
    capture_io { @runner.run(robot, "hello", tools: nil) }
  end

  def test_run_warns_naming_dropped_count_when_capping
    robot = build_non_network_robot
    robot.stubs(:local_tools).returns(make_tools(191))
    robot.stubs(:mcp_tools).returns([])
    robot.stubs(:run).returns(@result)
    _out, err = capture_io { @runner.run(robot, "hello", tools: nil) }
    assert_match(/exceeds the provider limit of 128/, err)
    assert_match(/dropping 63/, err)
  end

  def test_run_keeps_inherit_when_robot_tool_count_under_limit
    robot = build_non_network_robot
    robot.stubs(:local_tools).returns(make_tools(10))
    robot.stubs(:mcp_tools).returns([])
    robot.expects(:run).with("hello", mcp: :inherit, tools: :inherit).returns(@result)
    @runner.run(robot, "hello", tools: nil)
  end

  def test_run_caps_explicit_tool_list_over_limit
    robot = build_non_network_robot
    names = (1..200).map { |i| "tool_#{i}" }
    robot.expects(:run).with("hello", mcp: :inherit, tools: names.first(128)).returns(@result)
    capture_io { @runner.run(robot, "hello", tools: names) }
  end

  def test_run_passes_tool_list_when_provided
    robot = build_non_network_robot
    robot.expects(:run).with("hello", mcp: :inherit, tools: %w[tool_a tool_b]).returns(@result)
    @runner.run(robot, "hello", tools: %w[tool_a tool_b])
  end

  def test_run_collects_streamed_chunks_into_content
    robot = build_non_network_robot
    chunk = mock('chunk')
    chunk.stubs(:respond_to?).with(:content).returns(true)
    chunk.stubs(:content).returns("hello ")
    # Simulate robot.run yielding a chunk
    robot.stubs(:run).yields(chunk).returns(@result)
    _result, content, _elapsed = @runner.run(robot, "hi")
    assert_equal "hello ", content
  end

  def test_run_collects_chunk_using_to_s_when_no_content_method
    robot = build_non_network_robot
    chunk = mock('chunk')
    chunk.stubs(:respond_to?).with(:content).returns(false)
    chunk.stubs(:to_s).returns("raw text")
    robot.stubs(:run).yields(chunk).returns(@result)
    _result, content, _elapsed = @runner.run(robot, "hi")
    assert_equal "raw text", content
  end

  def test_run_skips_empty_chunks
    robot = build_non_network_robot
    chunk = mock('chunk')
    chunk.stubs(:respond_to?).with(:content).returns(true)
    chunk.stubs(:content).returns("")  # empty — should be skipped
    robot.stubs(:run).yields(chunk).returns(@result)
    _result, content, _elapsed = @runner.run(robot, "hi")
    assert_nil content  # empty chunk excluded, streamed stays empty → nil
  end

  def test_run_network_uses_message_form
    network = mock('network')
    network.stubs(:is_a?).with(RobotLab::Network).returns(true)
    network.stubs(:network?).returns(true)
    network.expects(:run).with("hello", mcp: :inherit, tools: :inherit).returns(@result)
    @runner.run(network, "hello")
  end

  private

  def build_non_network_robot
    robot = mock('robot')
    robot.stubs(:is_a?).with(RobotLab::Network).returns(false)
    robot.stubs(:network?).returns(false)
    robot
  end

  # n tool doubles named tool_1..tool_n.
  def make_tools(count)
    (1..count).map do |i|
      t = mock("tool#{i}")
      t.stubs(:name).returns("tool_#{i}")
      t
    end
  end
end

class StreamingRunnerThinkingTest < Minitest::Test
  def test_every_split_of_the_opening_and_closing_tags
    text = 'Hello <think>secret reasoning</think> world'
    assert_stream 'Hello  world', [text]
    (1...text.length).each do |cut|
      assert_stream 'Hello  world', [text[...cut], text[cut..]]
    end
  end

  def test_multiple_blocks_split_one_character_at_a_time
    text = '你好<think>一</think>🌍<think>二</think>！'
    assert_stream '你好🌍！', [text]
    assert_stream '你好🌍！', text.chars
  end

  def test_mismatched_prefixes_and_empty_chunks
    assert_stream 'a <thing> b', ['a <thi', '', 'ng><th', '', 'ink>x</thi', 's></thi', '', 'nk> b']
  end

  def test_flushes_incomplete_opening_tags
    assert_stream '<', ['<']
    assert_stream '1 <', ['1 ', '<']
    assert_stream 'text<think', ['text<', 'thi', 'nk']
  end

  def test_no_streamed_text_returns_nil
    assert_stream nil, []
    assert_stream nil, ['', '']
    assert_stream nil, [RubyLLM::Chunk.new(role: :assistant, content: nil)]
  end

  def test_fully_filtered_stream_returns_an_empty_string_without_a_header
    assert_stream '', ['<think>secret</think>']
    assert_stream '', ['<thi', 'nk>secret</thi', 'nk>']
  end

  def test_halted_tool_reply_is_left_to_the_presenter_after_hidden_text
    result = halted_tool_result('Filed', reply: 'Filed')
    assert_stream nil, ['<think>secret</think>'], result: result
    assert_stream nil, ['<thi', 'nk>secret</thi', 'nk>'], result: result
    assert_stream 'Ready', ['<think>secret</think>Ready'], result: result
  end

  def test_empty_halted_tool_result_does_not_reveal_the_assistant_reply_from_history
    result = halted_tool_result('', reply: '<think>secret</think>')
    assert_stream '', ['<think>secret</think>'], result: result
    assert_stream '', ['<thi', 'nk>secret</thi', 'nk>'], result: result
  end

  def test_unclosed_thinking_stays_hidden_and_does_not_affect_the_next_turn
    assert_stream '', ['<think>secret</th']
    assert_stream 'ink>answer', ['ink>answer']
    assert_stream 'visible', ['visible<think>secret<']
  end

  def test_show_thinking_keeps_the_original_text
    text = '<think>reasoning</think>answer<'
    assert_stream text, text.chars, show_thinking: true
    assert_stream 'answer<', text.chars
  end

  def test_first_visible_text_stops_the_spinner_without_waiting_for_the_next_tag
    capture_io do
      _, content = stream do |write|
        write.call(RubyLLM::Chunk.new(role: :assistant, content: '<thi'))
        write.call(RubyLLM::Chunk.new(role: :assistant, content: 'nk>hidden</thi'))
        assert_empty $stdout.string
        assert spinner.spinning?

        write.call(RubyLLM::Chunk.new(role: :assistant, content: 'nk>visible<'))
        assert_equal 'AI: visible', $stdout.string
        assert spinner.done?
      end
      assert_equal 'AI: visible<', $stdout.string
      assert_equal 'visible<', content
    end
  end

  def test_interrupted_stream_stops_the_spinner_without_flushing_a_partial_tag
    stdout, = capture_io do
      assert_raises(EOFError) do
        stream do |write|
          IO.pipe do |reader, writer|
            writer.write('<thi')
            writer.close
            loop { write.call(reader.readpartial(4)) }
          end
        end
      end
    end
    assert_empty stdout
    assert spinner.done?
    assert_stream 'nk>answer', ['nk>answer']
  end

  private

  def stream(show_thinking: false, &)
    @runner ||= AIA::StreamingRunner.new
    @runner.send(:stream_answer, 'AI: ', 'Processing...', show_thinking:, &)
  end

  def spinner
    @runner.instance_variable_get(:@spinner)
  end

  def halted_tool_result(content, reply:)
    raw = RubyLLM::Message.new(role: :tool, content: content, tool_call_id: 'file', finish_reason: :halted)
    output = RobotLab::TextMessage.new(role: 'assistant', content: reply)
    RobotLab::RobotResult.new(robot_name: 'Filer', output: [output], raw: raw)
  end

  def assert_stream(expected, chunks, show_thinking: false, result: nil)
    content = nil
    stdout, = capture_io do
      returned, content = stream(show_thinking:) do |write|
        chunks.each(&write)
        result
      end
      assert_same result, returned if result
    end

    expected_output = expected.to_s.empty? ? '' : "AI: #{expected}"
    assert_equal expected_output, stdout, chunks.inspect
    if expected.nil?
      assert_nil content
    else
      assert_equal expected, content
    end
  end
end
