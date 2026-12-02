# frozen_string_literal: true

# lib/aia/narration.rb
#
# With --verbose, robot_lab's Narrator says what each robot is doing as it
# happens: "Tobor: thinking…" before every LLM call, "→ read_file
# path=\"a.rb\"" before every tool call, "✗ ..." when a tool fails. It
# covers every robot aia runs, recruits and special-mode robots included.
#
# Narrator writes with #puts to the IO it is given. aia gives it a
# NarrationOutput on $stderr, so narration never reaches piped stdout, and
# each line is kept off the two lines that are being redrawn or written
# while a turn runs: the spinner's (the spinner is paused, its line cleared,
# and it resumes below the narration) and the streamed answer's (a line the
# answer left open on the terminal is ended first).
#
# aia's own one-line notes on stderr (learnings loaded, RobotSync's notes,
# a /model carry-over, a failed learnings or session write) go through
# NarrationOutput.note, so they take the same lock and the same care: a
# narration line from a robot running in another thread never lands in the
# middle of one, and neither is drawn over the spinner.

module AIA
  module Narration
    module_function

    # Register RobotLab::Narrator when +config+ has --verbose on.
    #
    # @param config [AIA::Config]
    # @param registry [RobotLab::HookRegistry]
    # @param output [#puts] where narration goes
    # @return [Class, nil] RobotLab::Narrator when narration is on
    def enable(config, registry = RobotLab.hooks, output: NarrationOutput.new)
      return nil unless config&.flags&.verbose == true

      RobotLab::Narrator.output = output
      HookInstaller.register(RobotLab::Narrator, registry)
      RobotLab::Narrator
    end
  end

  # The IO Narrator writes to (see Narration).
  class NarrationOutput
    LOCK = Mutex.new

    @line_open = false

    class << self
      # Write one note line on +io+ the way narration lines are written.
      #
      # @param line [String]
      # @param io [IO]
      def note(line, io: $stderr)
        new(io).puts(line)
      end

      # StreamingRunner reports each piece of answer it printed. A piece that
      # does not end a line leaves the line open, when stdout is the terminal.
      #
      # @param text [String]
      # @param terminal [Boolean] whether stdout is a terminal
      def wrote(text, terminal: $stdout.tty?)
        @line_open = terminal && !text.to_s.end_with?("\n")
      end

      # A new turn starts on a fresh line, and a finished one has ended its line.
      def reset!
        @line_open = false
      end

      def line_open?
        @line_open
      end
    end

    # @param io [IO]
    # @param spinner [#call] returns the spinner of the turn in progress, or nil
    def initialize(io = $stderr, spinner: -> { ToolApprover.spinner })
      @io      = io
      @spinner = spinner
    end

    # Write one narration line.
    #
    # @param line [String]
    def puts(line)
      LOCK.synchronize do
        clear_of_spinner do
          end_open_line
          @io.puts(line)
        end
      end
      nil
    end

    private

    # Run the block with a spinning spinner paused and its line cleared.
    # A paused spinner (an approval question is on screen) is left alone.
    def clear_of_spinner
      spinner = @spinner.call
      return yield unless spinner&.spinning? && !spinner.paused?

      spinner.pause
      spinner.clear_line
      begin
        yield
      ensure
        spinner.resume
      end
    end

    def end_open_line
      return unless self.class.line_open?

      @io.print("\n")
      self.class.reset!
    end
  end
end
