# frozen_string_literal: true

# test/aia/session_tracker_test.rb

require_relative '../test_helper'
require_relative '../../lib/aia'

class SessionTrackerTest < Minitest::Test
  include LLMResultFactory

  def setup
    @tracker = AIA::SessionTracker.new
  end

  # =========================================================================
  # Initialization
  # =========================================================================

  def test_initialization_starts_with_zero_turn_count
    assert_equal 0, @tracker.turn_count
  end

  def test_initialization_starts_with_zero_total_cost
    assert_equal 0.0, @tracker.total_cost
  end

  def test_initialization_starts_with_zero_total_tokens
    assert_equal 0, @tracker.total_tokens
  end

  def test_initialization_starts_with_empty_turns
    assert_empty @tracker.turns
  end

  # =========================================================================
  # record_turn — increments turn_count
  # =========================================================================

  def test_record_turn_increments_turn_count
    result = build_mock_result(input_tokens: 10, output_tokens: 20)

    @tracker.record_turn(model: "gpt-4o-mini", input: "hello", result: result)
    assert_equal 1, @tracker.turn_count

    @tracker.record_turn(model: "gpt-4o-mini", input: "world", result: result)
    assert_equal 2, @tracker.turn_count

    @tracker.record_turn(model: "claude-sonnet-4-5", input: "test", result: result)
    assert_equal 3, @tracker.turn_count
  end

  # =========================================================================
  # record_turn — accumulates metrics
  # =========================================================================

  def test_record_turn_accumulates_token_counts
    result1 = build_mock_result(input_tokens: 100, output_tokens: 50)
    result2 = build_mock_result(input_tokens: 200, output_tokens: 80)

    @tracker.record_turn(model: "gpt-4o-mini", input: "first", result: result1)
    assert_equal 150, @tracker.total_tokens

    @tracker.record_turn(model: "gpt-4o-mini", input: "second", result: result2)
    assert_equal 430, @tracker.total_tokens
  end

  def test_record_turn_stores_turn_data
    result = build_mock_result(input_tokens: 50, output_tokens: 25)

    @tracker.record_turn(model: "gpt-4o-mini", input: "hello world", result: result)

    assert_equal 1, @tracker.turns.length
    turn = @tracker.turns.first

    assert_equal "gpt-4o-mini", turn[:model]
    assert_equal 11, turn[:input_length]
    assert_equal 50, turn[:input_tokens]
    assert_equal 25, turn[:output_tokens]
    assert_equal 75, turn[:tokens]
    assert_instance_of Time, turn[:timestamp]
  end

  def test_record_turn_stores_elapsed_time
    result = build_mock_result(input_tokens: 10, output_tokens: 5)

    @tracker.record_turn(model: "gpt-4o-mini", input: "test", result: result, elapsed: 3.7)

    turn = @tracker.turns.first
    assert_equal 3.7, turn[:elapsed]
  end

  def test_record_turn_defaults_elapsed_to_zero
    result = build_mock_result(input_tokens: 10, output_tokens: 5)

    @tracker.record_turn(model: "gpt-4o-mini", input: "test", result: result)

    turn = @tracker.turns.first
    assert_equal 0, turn[:elapsed]
  end

  def test_record_turn_extracts_tokens_from_robot_result
    result = robot_result(input_tokens: 100, output_tokens: 50, model_id: 'gpt-4o-mini', robot_name: 'Spark')

    @tracker.record_turn(model: "gpt-4o-mini", input: "test", result: result)

    turn = @tracker.turns.first
    assert_equal 100, turn[:input_tokens]
    assert_equal 50, turn[:output_tokens]
    assert_equal 150, turn[:tokens]
  end

  def test_record_turn_prices_by_the_raw_model_id
    result = robot_result(input_tokens: 1_000_000, output_tokens: 1_000_000, model_id: 'gpt-4o', robot_name: 'Spark')
    AIA::CostCalculator.expects(:calculate)
                       .with(model_id: 'gpt-4o', input_tokens: 1_000_000, output_tokens: 1_000_000)
                       .returns(available: true, total_cost: 12.5)

    @tracker.record_turn(model: "gpt-4o", input: "test", result: result)

    assert_in_delta 12.5, @tracker.turns.first[:cost], 0.0001
  end

  def test_record_turn_records_decisions_when_provided
    result = build_mock_result(input_tokens: 10, output_tokens: 5)
    mock_decisions = mock('decisions')
    mock_decisions.stubs(:to_h).returns({ classifications: [{ domain: "code" }] })

    @tracker.record_turn(
      model: "gpt-4o-mini",
      input: "test",
      result: result,
      decisions: mock_decisions
    )

    turn = @tracker.turns.first
    assert_equal({ classifications: [{ domain: "code" }] }, turn[:decisions])
  end

  def test_record_turn_records_nil_decisions_when_not_provided
    result = build_mock_result(input_tokens: 10, output_tokens: 5)

    @tracker.record_turn(model: "gpt-4o-mini", input: "test", result: result)

    turn = @tracker.turns.first
    assert_nil turn[:decisions]
  end

  def test_record_turn_handles_result_without_output
    plain_result = Object.new

    @tracker.record_turn(model: "gpt-4o-mini", input: "test", result: plain_result)

    assert_equal 1, @tracker.turn_count
    assert_equal 0, @tracker.total_tokens
    turn = @tracker.turns.first
    assert_equal 0, turn[:tokens]
  end

  def test_record_turn_handles_nil_input
    result = build_mock_result(input_tokens: 10, output_tokens: 5)

    @tracker.record_turn(model: "gpt-4o-mini", input: nil, result: result)

    turn = @tracker.turns.first
    assert_equal 0, turn[:input_length]
  end

  # =========================================================================
  # record_model_switch
  # =========================================================================

  def test_record_model_switch_records_event
    @tracker.record_model_switch(from: "gpt-4o-mini", to: "claude-sonnet-4-5")

    assert_equal 1, @tracker.turns.length
    event = @tracker.turns.first

    assert_equal :model_switch, event[:type]
    assert_equal "gpt-4o-mini", event[:from]
    assert_equal "claude-sonnet-4-5", event[:to]
    assert_equal "user_request", event[:reason]
    assert_instance_of Time, event[:timestamp]
  end

  def test_record_model_switch_with_custom_reason
    @tracker.record_model_switch(
      from: "gpt-4o-mini",
      to: "gpt-4o",
      reason: "rule_engine"
    )

    event = @tracker.turns.first
    assert_equal "rule_engine", event[:reason]
  end

  def test_record_model_switch_does_not_increment_turn_count
    @tracker.record_model_switch(from: "gpt-4o-mini", to: "gpt-4o")

    assert_equal 0, @tracker.turn_count,
                 "Model switch events should not increment turn_count"
  end

  # =========================================================================
  # record_user_feedback
  # =========================================================================

  def test_record_user_feedback_attaches_to_last_turn
    result = build_mock_result(input_tokens: 10, output_tokens: 5)
    @tracker.record_turn(model: "gpt-4o-mini", input: "hello", result: result)

    @tracker.record_user_feedback(satisfied: true)

    last_turn = @tracker.turns.last
    assert_equal true, last_turn[:user_satisfied]
  end

  def test_record_user_feedback_negative
    result = build_mock_result(input_tokens: 10, output_tokens: 5)
    @tracker.record_turn(model: "gpt-4o-mini", input: "hello", result: result)

    @tracker.record_user_feedback(satisfied: false)

    last_turn = @tracker.turns.last
    assert_equal false, last_turn[:user_satisfied]
  end

  def test_record_user_feedback_does_nothing_when_no_turns
    # Should not raise when turns array is empty
    @tracker.record_user_feedback(satisfied: true)
    assert_empty @tracker.turns
  end

  def test_record_user_feedback_overwrites_previous_feedback
    result = build_mock_result(input_tokens: 10, output_tokens: 5)
    @tracker.record_turn(model: "gpt-4o-mini", input: "hello", result: result)

    @tracker.record_user_feedback(satisfied: true)
    assert_equal true, @tracker.turns.last[:user_satisfied]

    @tracker.record_user_feedback(satisfied: false)
    assert_equal false, @tracker.turns.last[:user_satisfied]
  end

  def test_record_user_feedback_attaches_to_model_switch_event_if_last
    result = build_mock_result(input_tokens: 10, output_tokens: 5)
    @tracker.record_turn(model: "gpt-4o-mini", input: "hello", result: result)
    @tracker.record_model_switch(from: "gpt-4o-mini", to: "gpt-4o")

    @tracker.record_user_feedback(satisfied: false)

    # Feedback goes to the last entry which is the model switch event
    last_entry = @tracker.turns.last
    assert_equal :model_switch, last_entry[:type]
    assert_equal false, last_entry[:user_satisfied]
  end

  # =========================================================================
  # to_facts
  # =========================================================================

  def test_to_facts_returns_stats_hash
    facts = @tracker.to_facts

    assert_instance_of Hash, facts
    assert_equal 0, facts[:turn_count]
    assert_equal 0.0, facts[:total_cost]
    assert_equal 0, facts[:total_tokens]
  end

  def test_to_facts_reflects_accumulated_state
    result1 = build_mock_result(input_tokens: 100, output_tokens: 50)
    result2 = build_mock_result(input_tokens: 200, output_tokens: 100)

    @tracker.record_turn(model: "gpt-4o-mini", input: "first", result: result1)
    @tracker.record_turn(model: "gpt-4o-mini", input: "second", result: result2)

    facts = @tracker.to_facts

    assert_equal 2, facts[:turn_count]
    assert_equal 450, facts[:total_tokens]
    assert_kind_of Numeric, facts[:total_cost]
  end

  def test_to_facts_contains_required_keys
    facts = @tracker.to_facts

    assert facts.key?(:turn_count), "Expected :turn_count key"
    assert facts.key?(:total_cost), "Expected :total_cost key"
    assert facts.key?(:total_tokens), "Expected :total_tokens key"
  end

  # =========================================================================
  # reset!
  # =========================================================================

  def test_reset_clears_turn_count
    result = build_mock_result(input_tokens: 10, output_tokens: 5)
    @tracker.record_turn(model: "gpt-4o-mini", input: "hello", result: result)
    assert_equal 1, @tracker.turn_count

    @tracker.reset!

    assert_equal 0, @tracker.turn_count
  end

  def test_reset_clears_total_cost
    result = build_mock_result(input_tokens: 10, output_tokens: 5)
    @tracker.record_turn(model: "gpt-4o-mini", input: "hello", result: result)

    @tracker.reset!

    assert_equal 0.0, @tracker.total_cost
  end

  def test_reset_clears_total_tokens
    result = build_mock_result(input_tokens: 100, output_tokens: 50)
    @tracker.record_turn(model: "gpt-4o-mini", input: "hello", result: result)
    assert_equal 150, @tracker.total_tokens

    @tracker.reset!

    assert_equal 0, @tracker.total_tokens
  end

  def test_reset_clears_turns
    result = build_mock_result(input_tokens: 10, output_tokens: 5)
    @tracker.record_turn(model: "gpt-4o-mini", input: "hello", result: result)
    @tracker.record_model_switch(from: "gpt-4o-mini", to: "gpt-4o")
    refute_empty @tracker.turns

    @tracker.reset!

    assert_empty @tracker.turns
  end

  def test_reset_clears_everything
    result = build_mock_result(input_tokens: 100, output_tokens: 50)
    @tracker.record_turn(model: "gpt-4o-mini", input: "hello", result: result)
    @tracker.record_turn(model: "gpt-4o", input: "world", result: result)
    @tracker.record_model_switch(from: "gpt-4o-mini", to: "gpt-4o")
    @tracker.record_user_feedback(satisfied: true)

    @tracker.reset!

    assert_equal 0, @tracker.turn_count
    assert_equal 0.0, @tracker.total_cost
    assert_equal 0, @tracker.total_tokens
    assert_empty @tracker.turns

    # to_facts should also reflect the reset
    facts = @tracker.to_facts
    assert_equal 0, facts[:turn_count]
    assert_equal 0.0, facts[:total_cost]
    assert_equal 0, facts[:total_tokens]
  end

  def test_reset_allows_fresh_recording
    result = build_mock_result(input_tokens: 100, output_tokens: 50)
    @tracker.record_turn(model: "gpt-4o-mini", input: "before reset", result: result)

    @tracker.reset!

    @tracker.record_turn(model: "gpt-4o", input: "after reset", result: result)

    assert_equal 1, @tracker.turn_count
    assert_equal 150, @tracker.total_tokens
    assert_equal 1, @tracker.turns.length
    assert_equal "gpt-4o", @tracker.turns.first[:model]
  end

  # =========================================================================
  # record_turn — network (SimpleFlow::Result) expansion
  # =========================================================================

  def test_record_turn_expands_network_result_into_per_robot_entries
    robot_a = robot_result(input_tokens: 100, output_tokens: 50, model_id: 'claude-sonnet-4', robot_name: 'Lyric', duration: 4.2,
                           reply: 'Response A')
    robot_b = robot_result(input_tokens: 200, output_tokens: 80, model_id: 'gpt-4o-mini', robot_name: 'Spark', duration: 2.1,
                           reply: 'Response B')

    flow_result = SimpleFlow::Result.new(
      :ok, context: { lyric: robot_a, spark: robot_b }
    )

    @tracker.record_turn(model: 'ignored', input: 'hello', result: flow_result, elapsed: 4.2)

    assert_equal 1, @tracker.turn_count
    assert_equal 2, @tracker.turns.size

    assert_equal 'claude-sonnet-4', @tracker.turns[0][:model]
    assert_equal 100, @tracker.turns[0][:input_tokens]
    assert_equal 50, @tracker.turns[0][:output_tokens]
    assert_in_delta 4.2, @tracker.turns[0][:elapsed], 0.01

    assert_equal 'gpt-4o-mini', @tracker.turns[1][:model]
    assert_equal 200, @tracker.turns[1][:input_tokens]
    assert_equal 80, @tracker.turns[1][:output_tokens]
    assert_in_delta 2.1, @tracker.turns[1][:elapsed], 0.01

    assert_equal 430, @tracker.total_tokens
  end

  def test_record_turn_network_skips_run_params
    robot = robot_result(input_tokens: 100, output_tokens: 50, model_id: 'gpt-4o-mini', robot_name: 'Spark', duration: 1.0)

    flow_result = SimpleFlow::Result.new(
      :ok, context: { run_params: { message: 'test' }, spark: robot }
    )

    @tracker.record_turn(model: 'ignored', input: 'hello', result: flow_result)

    assert_equal 1, @tracker.turns.size
    assert_equal 'gpt-4o-mini', @tracker.turns[0][:model]
  end

  def test_record_turn_network_falls_back_to_robot_name_when_no_model_id
    robot = robot_result(input_tokens: 100, output_tokens: 50, robot_name: 'Slate', duration: 5.0, reply: 'text')

    flow_result = SimpleFlow::Result.new(
      :ok, context: { slate: robot }
    )

    @tracker.record_turn(model: 'ignored', input: 'hello', result: flow_result)

    assert_equal 'Slate', @tracker.turns[0][:model]
  end

  # =========================================================================
  # record_turn — network similarity scoring
  # =========================================================================

  def test_record_turn_network_stores_similarity_scores
    robot_a = robot_result(input_tokens: 100, output_tokens: 50, model_id: 'claude-sonnet-4', robot_name: 'Lyric', duration: 4.2,
                           reply: 'Ruby is a dynamic programming language focused on simplicity.')
    robot_b = robot_result(input_tokens: 200, output_tokens: 80, model_id: 'gpt-4o-mini', robot_name: 'Spark', duration: 2.1,
                           reply: 'Ruby is a dynamic programming language that focuses on simplicity.')

    flow_result = SimpleFlow::Result.new(
      :ok, context: { lyric: robot_a, spark: robot_b }
    )

    @tracker.record_turn(model: 'ignored', input: 'hello', result: flow_result)

    assert_nil @tracker.turns[0][:similarity], "First model should have nil similarity (reference)"
    assert_kind_of Float, @tracker.turns[1][:similarity]
    assert @tracker.turns[1][:similarity] > 0.0, "Similar responses should have positive similarity"
    assert @tracker.turns[1][:similarity] <= 1.0, "Similarity should be <= 1.0"
  end

  def test_record_turn_network_single_robot_has_no_similarity
    robot = robot_result(input_tokens: 100, output_tokens: 50, model_id: 'gpt-4o-mini', robot_name: 'Spark', duration: 1.0, reply: 'text')

    flow_result = SimpleFlow::Result.new(
      :ok, context: { spark: robot }
    )

    @tracker.record_turn(model: 'ignored', input: 'hello', result: flow_result)

    assert_nil @tracker.turns[0][:similarity]
  end

  # =========================================================================
  # record_run — runs the TurnRecorder hook reports
  # =========================================================================

  def test_record_run_counts_usage_but_not_a_turn
    @tracker.record_run(model: 'gpt-4o-mini', robot: 'Scout', elapsed: 1.5,
                        result: robot_result(input_tokens: 100, output_tokens: 50))

    assert_equal 0, @tracker.turn_count
    assert_equal 150, @tracker.total_tokens
    assert_equal ['gpt-4o-mini', 'Scout', 1.5, 0], @tracker.turns.first.values_at(:model, :robot, :elapsed, :input_length)
  end

  def test_record_run_keeps_the_purpose_and_a_turn_that_takes_it_over_drops_it
    labelled = robot_result(input_tokens: 10, output_tokens: 5)
    @tracker.record_run(model: 'gpt-4o-mini', result: robot_result(input_tokens: 100, output_tokens: 50), purpose: 'probe')
    @tracker.record_run(model: 'gpt-4o-mini', result: labelled, purpose: 'decompose')

    @tracker.record_turn(model: 'gpt-4o-mini', input: 'hello', result: labelled)

    assert_equal(['probe', nil], @tracker.turns.map { it[:purpose] })
  end

  def test_record_run_prefers_the_model_the_response_names
    @tracker.record_run(model: 'alias', result: robot_result(input_tokens: 1, output_tokens: 1, model_id: 'gpt-4o'))

    assert_equal 'gpt-4o', @tracker.turns.first[:model]
  end

  def test_record_run_ignores_a_run_already_recorded
    result = robot_result(input_tokens: 100, output_tokens: 50)
    2.times { @tracker.record_run(model: 'gpt-4o-mini', result: result) }

    assert_equal 1, @tracker.turns.size
  end

  def test_record_run_skips_a_run_without_tokens
    @tracker.record_run(model: 'gpt-4o-mini', result: robot_result(input_tokens: 0, output_tokens: 0))

    assert_empty @tracker.turns
  end

  def test_record_turn_takes_over_a_recorded_run
    result = robot_result(input_tokens: 100, output_tokens: 50)
    @tracker.record_run(model: 'gpt-4o-mini', result: result)

    @tracker.record_turn(model: 'chief-model', input: 'hello', result: result)

    assert_equal 1, @tracker.turn_count
    assert_equal 150, @tracker.total_tokens
    assert_equal(['chief-model'], @tracker.turns.map { it[:model] })
  end

  # An answer recovered after a budget stop is a new result around the same
  # raw message as the one the hook recorded.
  def test_record_turn_recognizes_a_run_by_its_raw_message
    first = robot_result(input_tokens: 100, output_tokens: 50)
    again = RobotLab::RobotResult.new(robot_name: 'Spark', output: [], raw: first.raw,
                                      input_tokens: 100, output_tokens: 50)
    @tracker.record_run(model: 'gpt-4o-mini', result: first)

    @tracker.record_turn(model: 'gpt-4o-mini', input: 'hello', result: again)

    assert_equal 150, @tracker.total_tokens
  end

  def test_a_run_reported_after_its_turn_is_not_counted_again
    result = robot_result(input_tokens: 100, output_tokens: 50)
    @tracker.record_turn(model: 'gpt-4o-mini', input: 'hello', result: result)

    @tracker.record_run(model: 'gpt-4o-mini', result: result)

    assert_equal 1, @tracker.turns.size
  end

  def test_record_turn_takes_over_each_robot_of_a_network_turn
    a = robot_result(input_tokens: 100, output_tokens: 50, model_id: 'gpt-4o', robot_name: 'Lyric', reply: 'A')
    b = robot_result(input_tokens: 200, output_tokens: 80, model_id: 'gpt-4o-mini', robot_name: 'Spark', reply: 'B')
    other = robot_result(input_tokens: 7, output_tokens: 3)
    [b, other, a].each { @tracker.record_run(model: 'x', result: it) }

    @tracker.record_turn(model: 'ignored', input: 'hi',
                         result: SimpleFlow::Result.new(:ok, context: { run_params: {}, lyric: a, spark: b }))

    assert_equal([10, 150, 280], @tracker.turns.map { it[:tokens] })
    assert_equal 440, @tracker.total_tokens
  end

  def test_usage_key_is_the_raw_message_or_the_result
    result = robot_result(input_tokens: 1, output_tokens: 1)

    assert_same result.raw, AIA::SessionTracker.usage_key(result)
    assert_equal 'text', AIA::SessionTracker.usage_key('text')
  end

  def test_reset_forgets_recorded_runs
    result = robot_result(input_tokens: 100, output_tokens: 50)
    @tracker.record_run(model: 'gpt-4o-mini', result: result)
    @tracker.reset!

    @tracker.record_run(model: 'gpt-4o-mini', result: result)

    assert_equal 1, @tracker.turns.size
  end

  def test_runs_recorded_from_many_threads_are_all_counted
    results = Array.new(20) { robot_result(input_tokens: 1, output_tokens: 1) }
    results.map { |r| Thread.new { @tracker.record_run(model: 'gpt-4o-mini', result: r) } }.each(&:join)

    assert_equal 40, @tracker.total_tokens
  end

  private

  def build_mock_result(input_tokens: 0, output_tokens: 0)
    robot_result(input_tokens: input_tokens, output_tokens: output_tokens)
  end
end
