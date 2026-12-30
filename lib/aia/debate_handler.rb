# frozen_string_literal: true

# lib/aia/debate_handler.rb
#
# Multi-round debate between robots in a network.
# Each robot responds to the previous round's outputs until
# convergence is reached or a round limit is hit.
# Uses TypedBus for bus attachment and SharedMemory for state.
# Uses Async::Barrier for concurrent robot execution per round.

require 'async'
require_relative 'network_memory_manager'

module AIA
  class DebateHandler
    include ContentExtractor
    include HandlerProtocol

    MAX_ROUNDS           = 5
    MIN_ROUNDS           = 2
    # A round converges when SimilarityScorer rates it this close to the
    # previous round. The scorer fits TF-IDF on the two rounds, so words both
    # share (speaker names, the topic) weigh little and the score tracks what
    # was said anew: 0.85 is reached when the robots mostly repeat
    # themselves. RobotLab::Convergence's plain term frequencies score a
    # round that rewords every point at about 0.86, so it is not used here
    # (test/aia/debate_convergence_test.rb).
    SIMILARITY_THRESHOLD = 0.85
    CONVERGENCE_SIGNAL   = "CONVERGED"

    # Sentinel value for a robot that failed to respond in a round.
    # Treated as empty string for convergence; rendered with [FAILED] marker.
    FailedResponse = Data.define(:robot_name, :error_message)

    def initialize(robot:, ui_presenter:, tracker:)
      @robot        = robot
      @ui_presenter = ui_presenter
      @tracker      = tracker
    end

    attr_writer :robot

    # Run a debate between robots in the network.
    #
    # @param context [HandlerContext] — reads context.prompt
    # @return [String, nil] formatted debate results, or nil if not applicable
    # :reek:TooManyStatements -- debate orchestration: per-round async fan-out, convergence check, tracking; stages share round state
    def handle(context)
      prompt = context.prompt
      return nil unless @robot.network?

      robots = @robot.crew
      return nil if robots.size < 2

      # Ensure all robots share a bus
      bus = TypedBus::MessageBus.new
      robots.each { |r| r.with_bus(bus) }

      @ui_presenter.display_info(
        "Debate between #{robots.map(&:name).join(', ')}..."
      )

      rounds = []

      MAX_ROUNDS.times do |round|
        round_no      = round + 1
        round_context = build_round_context(prompt, rounds)

        round_results = run_debate_round(robots, round_context, round, round_no)

        raise DebateError, "All robots failed in round #{round_no}" if
          round_results.all?(FailedResponse)

        previous = rounds.last
        rounds << round_results

        if converged?(round, round_results, previous)
          @ui_presenter.display_info("  Converged in round #{round_no}.")
          break
        end
      end

      @tracker.record_turn(
        model: AIA.config.models.first.name,
        input: prompt,
        result: rounds
      )

      format_rounds(rounds)
    end

    private

    # Run every robot once against the round context, concurrently, showing
    # each robot's response as soon as it arrives.
    # Returns one entry per robot: a result hash, or FailedResponse on error.
    def run_debate_round(robots, round_context, round, round_no)
      @ui_presenter.display_info("  Round #{round_no}: #{robots.map(&:name).join(' and ')} responding...")

      Sync do
        barrier = Async::Barrier.new
        tasks = robots.map do |robot|
          barrier.async do
            run_debater(robot, round_context, round).tap { |entry| show_turn(round_no, entry) }
          end
        end
        barrier.wait
        tasks.map(&:wait)
      end
    end

    # One robot's turn in one round.
    #
    # @return [Hash, FailedResponse] {robot:, content:} or the captured failure
    def run_debater(robot, round_context, round)
      name    = robot.name
      result  = robot.run(round_context, mcp: :inherit, tools: :inherit)
      content = extract_content(result)
      write_to_memory(round, name, content)
      { robot: name, content: content }
    rescue => e
      FailedResponse.new(robot_name: name, error_message: e.message)
    end

    # Display one debate turn under a "Round N · Name" heading.
    def show_turn(round_no, entry)
      if entry.is_a?(FailedResponse)
        @ui_presenter.display_robot_turn("Round #{round_no} · #{entry.robot_name}", "[FAILED] #{entry.error_message}")
      else
        @ui_presenter.display_robot_turn("Round #{round_no} · #{entry[:robot]}", entry[:content])
      end
    end

    def build_round_context(prompt, rounds)
      return prompt if rounds.empty?

      previous = rounds.last.map do |r|
        if r.is_a?(FailedResponse)
          "#{r.robot_name}: [FAILED: #{r.error_message}]"
        else
          "#{r[:robot]}: #{r[:content]}"
        end
      end.join("\n\n")

      <<~CONTEXT
        Topic: #{prompt}

        Previous round:
        #{previous}

        Respond to the points above. Say CONVERGED if you agree with the overall consensus and provide a final summary. Otherwise refine your position.
      CONTEXT
    end

    def converged?(round_index, current_results, previous_results)
      return false if round_index < MIN_ROUNDS - 1

      # Fast path: every robot explicitly signaled convergence.
      return true if all_signaled_convergence?(current_results)

      return false if previous_results.nil?

      current_text  = current_results.map  { |r| r.is_a?(FailedResponse) ? "" : r[:content].to_s }.join(" ")
      previous_text = previous_results.map { |r| r.is_a?(FailedResponse) ? "" : r[:content].to_s }.join(" ")

      scores = SimilarityScorer.score([previous_text, current_text])
      (scores[1] || 0.0) >= SIMILARITY_THRESHOLD
    end

    def all_signaled_convergence?(round_results)
      round_results.all? do |r|
        next false if r.is_a?(FailedResponse)
        r[:content].to_s.upcase.include?(CONVERGENCE_SIGNAL)
      end
    end

    def write_to_memory(round, robot_name, content)
      return unless @robot.respond_to?(:memory)

      NetworkMemoryManager.write_as(@robot.memory, robot_name, :"debate_r#{round}_#{robot_name}", content)
    end

    def format_rounds(rounds)
      lines = []
      rounds.each_with_index do |round, i|
        lines << "### Round #{i + 1}"
        round.each do |entry|
          lines << if entry.is_a?(FailedResponse)
                     "**#{entry.robot_name}**: [FAILED] #{entry.error_message}\n"
                   else
                     "**#{entry[:robot]}**: #{entry[:content]}\n"
                   end
        end
      end
      lines.join("\n")
    end
  end
end
