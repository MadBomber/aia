# frozen_string_literal: true

# lib/aia/session_tracker.rb
#
# Tracks session metrics and outcomes for the learning loop.
# Records per-turn data: model, tokens, cost, latency, decisions.
#
# Two kinds of record reach it. TurnRecorder, a robot_lab hook, reports
# every robot run (#record_run): the chief, a recruit, a /spawn specialist,
# a special mode's robots, the /compact summarizer, a probe. Those count
# toward the token and cost totals and /cost, never toward #turn_count, and
# carry a purpose label when they were not the conversation. The
# chat loop and the handlers report each user turn (#record_turn), which
# bumps #turn_count. When a turn names a run the hook already reported, the
# hook's entry is replaced by the turn's, so a run is never counted twice
# and a turn's /cost rows look as they always have.
#
# Runs are recorded from the threads robots run in, so every change and
# read of the records holds a lock.

module AIA
  class SessionTracker
    # One #record_turn call's arguments.
    Turn = Data.define(:model, :input, :result, :decisions, :elapsed)
    private_constant :Turn

    attr_reader :turn_count

    def initialize
      @turn_count = 0
      @turns = []
      # usage key (see .usage_key) => the entry #record_run added, or
      # :claimed once a turn has taken the run over
      @runs  = {}.compare_by_identity
      @mutex = Mutex.new
    end

    # What identifies one robot run's usage: its raw LLM message, which the
    # result robot_lab returns and an answer recovered after a budget stop
    # (RobotGuard.completed_result) share; the result itself when it has none.
    #
    # @param result [Object]
    # @return [Object]
    def self.usage_key(result)
      (result.raw if result.respond_to?(:raw)) || result
    end

    # @return [Array<Hash>] the recorded entries, oldest first
    def turns
      @mutex.synchronize { @turns.dup }
    end

    # @return [Float] what every recorded entry cost
    def total_cost
      @mutex.synchronize { @turns.sum { it[:cost] || 0.0 } }
    end

    # @return [Integer] the tokens of every recorded entry
    def total_tokens
      @mutex.synchronize { @turns.sum { it[:tokens] || 0 } }
    end

    # Record the usage of one robot run (TurnRecorder calls this for every
    # run). It counts toward the totals and /cost, not toward #turn_count. A
    # run already recorded or taken over by a turn, and a run that reports no
    # tokens, are left out.
    #
    # @param model [String] the model the robot ran
    # @param result [RobotLab::RobotResult] what the run returned
    # @param elapsed [Float, nil] seconds the run took
    # @param robot [String, nil] the robot's name
    # @param purpose [String, nil] what the run was for when not the
    #   conversation (see RunPurpose); shown by /cost
    def record_run(model:, result:, elapsed: nil, robot: nil, purpose: nil)
      key = self.class.usage_key(result)
      @mutex.synchronize do
        next if @runs.key?(key)

        metrics = extract_metrics(result, model)
        next if metrics[:tokens].zero?

        @runs[key] = run_entry(model, metrics, elapsed, robot).merge(purpose: purpose)
        @turns << @runs[key]
      end
    end

    # Record a completed turn.
    #
    # For network results (SimpleFlow::Result), records one entry per
    # robot so the /cost directive can show per-model breakdowns. Runs of
    # the turn that #record_run already recorded are taken over (see
    # #claim_runs), so they are counted once.
    #
    # @param model [String] model used (ignored for network results)
    # @param input [String] user input
    # @param result the LLM response
    # @param decisions [Hash, nil] routing decisions for this turn
    # @param elapsed [Float, nil] seconds the model took to respond
    def record_turn(model:, input:, result:, decisions: nil, elapsed: nil)
      turn = Turn.new(model: model, input: input, result: result, decisions: decisions, elapsed: elapsed)
      @mutex.synchronize do
        claim_runs(result)
        network_result?(result) ? record_network_turn(turn) : record_single_turn(turn)
      end
    end

    # Record a model switch event.
    #
    # @param from [String] previous model
    # @param to [String] new model
    # @param reason [String] reason for the switch
    def record_model_switch(from:, to:, reason: "user_request")
      entry = { type: :model_switch, from: from, to: to, reason: reason, timestamp: Time.now }
      @mutex.synchronize { @turns << entry }
    end

    # Record user feedback on the last response.
    #
    # @param satisfied [Boolean] whether the user was satisfied
    def record_user_feedback(satisfied:)
      @mutex.synchronize do
        last = @turns.last
        last[:user_satisfied] = satisfied if last
      end
    end

    # Export session stats as a hash for KBS fact assertion.
    #
    # @return [Hash] session statistics
    def to_facts
      {
        turn_count: @turn_count,
        total_cost: total_cost,
        total_tokens: total_tokens
      }
    end

    # Reset all tracked data.
    def reset!
      @mutex.synchronize do
        @turn_count = 0
        @turns.clear
        @runs.clear
      end
    end

    private

    def network_result?(result)
      defined?(SimpleFlow::Result) && result.is_a?(SimpleFlow::Result)
    end

    # The robot results a turn's +result+ carries: each robot's result of a
    # network turn, else the result itself.
    def run_results(result)
      return [result] unless network_result?(result)

      result.context.filter_map { |task_name, robot_result| robot_result unless task_name == :run_params }
    end

    # Take over the runs of +result+ that #record_run recorded: drop their
    # entries (the turn records them again, as it always has) and mark them
    # so a later report of the same run is ignored. Caller holds @mutex.
    def claim_runs(result)
      run_results(result).each do |run|
        key = self.class.usage_key(run)
        entry = @runs[key]
        @turns.delete_if { it.equal?(entry) } if entry.is_a?(Hash)
        @runs[key] = :claimed
      end
    end

    # A #record_run entry. It has no user input of its own.
    def run_entry(model, metrics, elapsed, robot)
      {
        model: metrics[:model_id] || model,
        robot: robot,
        input_length: 0,
        input_tokens: metrics[:input_tokens],
        output_tokens: metrics[:output_tokens],
        tokens: metrics[:tokens],
        cost: metrics[:cost],
        elapsed: elapsed || 0,
        decisions: nil,
        timestamp: Time.now
      }
    end

    # One turn entry for a single (non-network) result. Caller holds @mutex.
    def record_single_turn(turn)
      @turn_count += 1
      metrics = extract_metrics(turn.result)

      @turns << {
        model: turn.model,
        input_length: turn.input.to_s.length,
        input_tokens: metrics[:input_tokens],
        output_tokens: metrics[:output_tokens],
        tokens: metrics[:tokens],
        cost: metrics[:cost],
        elapsed: turn.elapsed || 0,
        decisions: turn.decisions&.to_h,
        timestamp: Time.now
      }
    end

    # Expand a network SimpleFlow::Result into one turn entry per robot.
    # Computes TF-IDF similarity of each response against the first.
    # Caller holds @mutex.
    # :reek:TooManyStatements -- collect entries and texts in one pass, then score and accumulate; splitting hides the pairing
    def record_network_turn(turn)
      @turn_count += 1
      now = Time.now

      # Collect robot data in order for similarity scoring
      robot_entries  = []
      response_texts = []

      turn.result.context.each do |task_name, robot_result|
        next if task_name == :run_params
        next unless robot_result.respond_to?(:raw)

        response_texts << extract_response_text(robot_result)
        robot_entries  << network_robot_entry(task_name, robot_result, turn, now)
      end

      # Compute similarity scores (first model is reference)
      scores = robot_entries.size > 1 ? SimilarityScorer.score(response_texts) : Array.new(robot_entries.size)

      robot_entries.each_with_index do |entry, i|
        entry[:similarity] = scores[i]
        @turns << entry
      end
    end

    # One turn entry for a single robot's result within a network flow.
    def network_robot_entry(task_name, robot_result, turn, now)
      metrics = extract_metrics(robot_result)
      name = robot_result.respond_to?(:robot_name) ? robot_result.robot_name : task_name.to_s

      {
        model: metrics[:model_id] || name,
        input_length: turn.input.to_s.length,
        input_tokens: metrics[:input_tokens],
        output_tokens: metrics[:output_tokens],
        tokens: metrics[:tokens],
        cost: metrics[:cost],
        elapsed: robot_result.respond_to?(:duration) ? (robot_result.duration || 0) : 0,
        decisions: turn.decisions&.to_h,
        timestamp: now
      }
    end

    def extract_response_text(robot_result)
      if robot_result.respond_to?(:reply)
        robot_result.reply.to_s
      elsif robot_result.respond_to?(:content)
        robot_result.content.to_s
      else
        ""
      end
    end

    # Token counts and cost of +result+. +model+, when given, prices a
    # result whose raw response names no model.
    def extract_metrics(result, model = nil)
      usage = Utility.token_usage(result) || {}
      input_tokens  = usage[:input_tokens]  || 0
      output_tokens = usage[:output_tokens] || 0
      model_id = usage[:model_id]

      tokens = input_tokens + output_tokens
      cost = tokens.positive? ? compute_cost(result, model_id || model, input_tokens, output_tokens) : 0.0

      { input_tokens: input_tokens, output_tokens: output_tokens, tokens: tokens, cost: cost, model_id: model_id }
    end

    # Compute cost from token counts and model pricing, preferring the model
    # id reported by the raw response. Falls back to 0.0 if pricing info is
    # unavailable.
    def compute_cost(result, model_id, input_tokens, output_tokens)
      model_id ||= if result.respond_to?(:robot_name)
                     result.robot_name
                   elsif result.respond_to?(:model_id)
                     result.model_id
                   end
      price = CostCalculator.calculate(model_id: model_id, input_tokens: input_tokens, output_tokens: output_tokens)
      price[:available] ? price[:total_cost] : 0.0
    end
  end
end
