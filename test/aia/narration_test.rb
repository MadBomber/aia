# frozen_string_literal: true

# test/aia/narration_test.rb
#
# robot_lab's Narrator under --verbose, and the output that keeps its lines
# off the spinner and the streamed answer. The narrator is registered on a
# registry of this test's own, never on robot_lab's global one.

require_relative '../test_helper'
require_relative '../../lib/aia'
require 'ostruct'
require 'stringio'

class NarrationTest < Minitest::Test
  # A spinner that writes what it does into the same IO as the narration.
  class FakeSpinner
    def initialize(io, spinning: true, paused: false)
      @io = io
      @spinning = spinning
      @paused = paused
    end

    def spinning? = @spinning
    def paused? = @paused
    def pause = @io.print('<pause>')
    def clear_line = @io.print('<clear>')
    def resume = @io.print('<resume>')
  end

  def setup
    @registry = RobotLab::HookRegistry.new
    @io = StringIO.new
    AIA::NarrationOutput.reset!
  end

  def teardown
    RobotLab::Narrator.output = nil
    AIA::NarrationOutput.reset!
    super
  end

  def config(verbose) = OpenStruct.new(flags: OpenStruct.new(verbose: verbose))

  def output(spinner = nil) = AIA::NarrationOutput.new(@io, spinner: -> { spinner })

  # --- Narration.enable -------------------------------------------------------

  def test_verbose_registers_the_narrator_with_aias_output
    out = output

    assert_equal RobotLab::Narrator, AIA::Narration.enable(config(true), @registry, output: out)
    assert_equal [RobotLab::Narrator], @registry.registrations.map(&:handler_class)
    assert_same out, RobotLab::Narrator.output
  end

  def test_enabling_twice_registers_once
    2.times { AIA::Narration.enable(config(true), @registry, output: output) }

    assert_equal 1, @registry.registrations.size
  end

  def test_off_by_default
    assert_nil AIA::Narration.enable(config(false), @registry, output: output)
    assert_nil AIA::Narration.enable(nil, @registry, output: output)
    assert_empty @registry.registrations
  end

  def test_the_default_output_is_stderr
    assert_same $stderr, AIA::NarrationOutput.new.instance_variable_get(:@io)
  end

  # A tool call made while a robot runs is narrated on the output.
  def test_a_tool_call_is_narrated
    AIA::Narration.enable(config(true), @registry, output: output)
    ctx = RobotLab::ToolCallHookContext.new(tool: stub(name: 'read_file'), tool_args: { path: 'a.rb' })

    RobotLab::Hooks.call(:before_tool_call, ctx, registries: [@registry])

    assert_equal "  · → read_file path=\"a.rb\"\n", @io.string
  end

  # --- NarrationOutput ---------------------------------------------------------

  def test_writes_a_line
    output.puts('  · Tobor: thinking…')

    assert_equal "  · Tobor: thinking…\n", @io.string
  end

  def test_a_spinning_spinner_is_paused_and_cleared_then_resumed
    output(FakeSpinner.new(@io)).puts('line')

    assert_equal "<pause><clear>line\n<resume>", @io.string
  end

  def test_a_paused_spinner_is_left_alone
    output(FakeSpinner.new(@io, paused: true)).puts('line')

    assert_equal "line\n", @io.string
  end

  def test_a_stopped_spinner_is_left_alone
    output(FakeSpinner.new(@io, spinning: false)).puts('line')

    assert_equal "line\n", @io.string
  end

  def test_the_spinner_resumes_when_writing_fails
    spinner = FakeSpinner.new(@io)
    @io.stubs(:puts).raises(IOError, 'closed')

    assert_raises(IOError) { output(spinner).puts('line') }
    assert_equal '<pause><clear><resume>', @io.string
  end

  def test_a_line_the_streamed_answer_left_open_is_ended_first
    AIA::NarrationOutput.wrote('The answer so far', terminal: true)

    output.puts('line')
    output.puts('next')

    assert_equal "\nline\nnext\n", @io.string
  end

  def test_a_streamed_piece_ending_its_line_leaves_nothing_open
    AIA::NarrationOutput.wrote("a whole line\n", terminal: true)

    refute AIA::NarrationOutput.line_open?
  end

  # Piped stdout is not on the terminal the narration is written to.
  def test_streaming_to_a_pipe_leaves_nothing_open
    AIA::NarrationOutput.wrote('partial', terminal: false)

    refute AIA::NarrationOutput.line_open?
  end

  def test_the_streaming_runner_reports_what_it_printed
    spinner = stub_everything('spinner')
    TTY::Spinner.stubs(:new).returns(spinner)
    robot = stub(local_tools: [], mcp_tools: [])
    robot.stubs(:run).yields('partial answer').returns(:result)
    AIA::NarrationOutput.expects(:wrote).with('partial answer')

    capture_io { AIA::StreamingRunner.new.run(robot, 'hi') }
  end

  # When the turn is over the presenter ends the answer's line; a narration
  # line or note after it (a directive's robot, a /model note) needs no
  # extra line break.
  def test_a_finished_streaming_run_leaves_nothing_open
    TTY::Spinner.stubs(:new).returns(stub_everything('spinner'))
    robot = stub(local_tools: [], mcp_tools: [])
    robot.stubs(:run).yields('partial answer').returns(:result)
    $stdout.stubs(:tty?).returns(true)

    capture_io { AIA::StreamingRunner.new.run(robot, 'hi') }

    refute AIA::NarrationOutput.line_open?
  end

  # aia's one-line stderr notes (learnings loaded, RobotSync, a /model
  # carry-over, a failed save) are written the way narration lines are.
  def test_a_note_is_written_like_a_narration_line
    AIA::NarrationOutput.wrote('The answer so far', terminal: true)
    AIA::ToolApprover.stubs(:spinner).returns(FakeSpinner.new(@io))

    AIA::NarrationOutput.note('Loaded 3 learnings', io: @io)

    assert_equal "<pause><clear>\nLoaded 3 learnings\n<resume>", @io.string
  end

  def test_a_note_goes_to_stderr_by_default
    _out, err = capture_io { AIA::NarrationOutput.note('Note: hello') }

    assert_equal "Note: hello\n", err
  end

  def test_the_robot_sync_and_learnings_notes_are_notes
    AIA::NarrationOutput.expects(:note).with('a note').twice

    AIA::RobotSync.new(AIA::Config.new, nil).instance_variable_get(:@notify).call('a note')
    AIA::LearningStore.new(dir: Dir.tmpdir, key: 'k').instance_variable_get(:@warn).call('a note')
  end
end
