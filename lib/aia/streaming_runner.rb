# frozen_string_literal: true

# lib/aia/streaming_runner.rb
#
# Encapsulates the streaming execution pattern used across ChatLoop,
# MentionRouter, and expert routing. Manages spinner lifecycle and
# streaming callback for any robot.

require "tty-spinner"

module AIA
  class StreamingRunner
    # Hard ceiling on tools sent to the provider. OpenAI and Anthropic both
    # reject tool arrays longer than 128. Overridable via config.max_tools.
    DEFAULT_MAX_TOOLS = 128

    def initialize
      @spinner = TTY::Spinner.new("[:spinner] Processing...", format: :bouncing_ball)
    end

    # Run a robot with streaming output.
    # Spinner shows until the first visible chunk arrives, then stops and
    # chunks are printed directly to stdout.
    #
    # @param robot [RobotLab::Robot, RobotLab::Network] the robot to run
    # @param prompt [String] the prompt to send
    # @param header [String] text printed before the first streamed chunk
    # @param spinner_message [String] spinner label
    # @param tools [Array<String>, nil] tool names to allow for this turn (nil = all)
    # @return [Array(Object, String or nil, Float)] [result, streamed_content_or_nil, elapsed_seconds]
    def run(robot, prompt, header: "\nAI:\n   ", spinner_message: "Processing...", tools: nil)
      stream_answer(header, spinner_message, show_thinking: show_thinking?) do |streaming_block|
        tools_param = resolve_tools_param(tools, robot)
        begin
          with_approval_spinner { robot.run(prompt, mcp: :inherit, tools: tools_param, &streaming_block) }
        rescue Exception => e # rubocop:disable Lint/RescueException
          overrun_answer(e, robot)
        end
      end
    end

    private

    def stream_answer(header, spinner_message, show_thinking:, &run)
      streamed = []
      @spinner.reset
      @spinner.update(title: spinner_message)
      @spinner.auto_spin
      NarrationOutput.reset!
      start_time = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      result, received_text = filter_chunks(run, show_thinking) do |text|
        write_chunk(text, header, streamed)
      end

      elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start_time
      [result, streamed_content(result, streamed, received_text), elapsed]
    ensure
      @spinner.stop if streamed.empty?
      NarrationOutput.reset!
    end

    def streamed_content(result, streamed, received_text)
      return nil unless received_text
      return streamed.join unless streamed.empty?

      raw = result.raw if result.respond_to?(:raw)
      return nil if raw.respond_to?(:halted?) && raw.halted? && raw.role == :tool && !raw.content.to_s.empty?

      ''
    end

    def filter_chunks(run, show_thinking)
      received_text = false
      in_think_block, pending = false, ''

      streaming_block = proc do |chunk|
        text = chunk.respond_to?(:content) ? chunk.content.to_s : chunk.to_s
        next if text.empty?

        received_text = true
        # qwen3 and similar local reasoning models embed thinking inline in the
        # content stream wrapped in <think>...</think> tags. Filter them out
        # unless --thinking is on.
        unless show_thinking
          text, in_think_block, pending = filter_thinking(text, in_think_block, pending)
        end
        yield text
      end

      result = run.call(streaming_block)
      yield pending unless in_think_block
      [result, received_text]
    end

    def write_chunk(text, header, streamed)
      return if text.empty?

      if streamed.empty?
        @spinner.stop
        print header
      end

      streamed << text
      $stdout.print(text)
      NarrationOutput.wrote(text)
    end

    # A call that completed but pushed the robot over its token or cost
    # budget raises after the answer was streamed; return that answer (see
    # GuardMonitor.answer_after) so it is presented and recorded like any
    # other. Any other error is re-raised.
    def overrun_answer(error, robot)
      GuardMonitor.answer_after(error, robot) || raise(error)
    end

    # Let ToolApprover pause this turn's spinner while an approval prompt is on screen.
    def with_approval_spinner
      ToolApprover.spinner = @spinner
      yield
    ensure
      ToolApprover.spinner = nil
    end

    # Translate the resolved tool list into robot_lab's ToolConfig vocabulary,
    # then clamp it to the provider's limit:
    #   nil   -> :inherit  (no filter active / filter errored — use the full set)
    #   []    -> :none     (filter ran and found nothing relevant — send no tools)
    #   names -> names     (filtered subset; ToolConfig.filter_tools applies them)
    # Distinguishing [] from nil is what lets a "nothing relevant" turn send zero
    # tools instead of the whole build-time set.
    def resolve_tools_param(tools, robot)
      param =
        if tools.nil?
          :inherit
        elsif tools.empty?
          :none
        else
          tools
        end

      enforce_tool_cap(param, robot)
    end

    # Clamp the effective tool list to the provider's maximum. Returns the
    # value unchanged when it's already within budget (including :none, and
    # :inherit when the robot's own tool count is under the cap). When over,
    # expands :inherit to the robot's tool names, trims to the cap, and warns —
    # a reduced tool set beats a failed turn.
    def enforce_tool_cap(tools_param, robot)
      return tools_param if tools_param == :none

      max   = max_tools
      names = tools_param == :inherit ? robot_tool_names(robot) : tools_param
      size  = names.size
      return tools_param if size <= max

      dropped = size - max
      $stderr.puts(
        "⚠ Tool list (#{size}) exceeds the provider limit of #{max}; " \
        "sending #{max}, dropping #{dropped}. Enable --auto-tool-filter or reduce " \
        "the available tools to control which ones are sent."
      )
      names.first(max)
    end

    # The provider tool cap, from config.max_tools when set, else the default.
    def max_tools
      configured = AIA.respond_to?(:config) && AIA.config.respond_to?(:max_tools) ? AIA.config.max_tools : nil
      configured&.positive? ? configured : DEFAULT_MAX_TOOLS
    end

    # The robot's full set of tool names (local + MCP). Used only to size and
    # trim an over-limit :inherit set.
    def robot_tool_names(robot)
      local = robot.respond_to?(:local_tools) ? Array(robot.local_tools) : []
      mcp   = robot.respond_to?(:mcp_tools)   ? Array(robot.mcp_tools)   : []
      (local + mcp).map { |t| ToolIntrospection.tool_name(t) }
    end

    def show_thinking?
      AIA.config&.flags&.thinking
    end

    # Strip <think>...</think> spans from a streaming chunk, handling the case
    # where tag boundaries fall between chunk deliveries.
    #
    # @param text [String] raw chunk text
    # @param in_think_block [Boolean] whether a <think> tag is currently open
    # @param pending [String]
    # @return [Array(String, Boolean, String)] [filtered_text, updated_in_think_block, pending]
    def filter_thinking(text, in_think_block, pending = '')
      text = pending + text unless pending.empty?
      output = +''

      loop do
        tag = in_think_block ? '</think>' : '<think>'
        if (idx = text.index(tag))
          output << text[...idx] unless in_think_block
          text = text[(idx + tag.length)..]
          in_think_block = !in_think_block
        else
          text, pending = split_pending_tag(text, tag)
          output << text unless in_think_block
          return [output, in_think_block, pending]
        end
      end
    end

    def split_pending_tag(text, tag)
      idx = text.rindex('<')
      return [text, ''] unless idx && tag.start_with?(text[idx..])

      [text[...idx], text[idx..]]
    end
  end
end
