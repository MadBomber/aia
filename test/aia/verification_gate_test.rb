# frozen_string_literal: true

# test/aia/verification_gate_test.rb
#
# /verify skips the reconciler request when the two independent answers
# already agree. The network tests run real robots whose LLM call (#ask) is
# replaced, so no request is made.

require_relative '../test_helper'
require_relative '../../lib/aia'
require_relative '../../lib/aia/verification_network'
require 'ostruct'

class VerificationGateTest < Minitest::Test
  include LLMResultFactory

  ANSWER = 'Canberra is the capital of Australia. It was chosen in 1908 as a compromise ' \
           'between Sydney and Melbourne, and Parliament first sat there in 1927.'

  def setup
    @hooks = RobotLab::HookRegistry.new
    RobotLab.stubs(:hooks).returns(@hooks)
  end

  def answer(text) = robot_result(input_tokens: 10, output_tokens: 5, reply: text)

  def compare(text_a, text_b, **)
    AIA::VerificationGate.compare(answer(text_a), answer(text_b), **)
  end

  # --- compare -----------------------------------------------------------------

  def test_identical_answers_agree
    outcome = compare(ANSWER, ANSWER)

    assert outcome.agreed
    assert_in_delta 1.0, outcome.score, 1e-9
  end

  # #282: the scorer returns 0.0 for texts shorter than 30 characters.
  def test_identical_short_answers_agree
    ['4', 'Canberra', 'Yes.'].each do |text|
      outcome = compare(text, text)

      assert outcome.agreed, "expected #{text.inspect} to agree with itself"
      assert_in_delta 1.0, outcome.score, 1e-9
    end
  end

  def test_short_answers_ignore_case_and_spacing
    assert compare('Yes.', '  yes.  ').agreed
  end

  def test_different_short_answers_do_not_agree
    refute compare('Yes.', 'No.').agreed
    refute compare('yes no', 'no yes').agreed
  end

  def test_the_same_words_reordered_agree
    reordered = 'It was chosen in 1908 as a compromise between Sydney and Melbourne, and Parliament first sat ' \
                'there in 1927. Canberra is the capital of Australia.'

    assert compare(ANSWER, reordered).agreed
  end

  def test_a_paraphrase_does_not_agree
    paraphrase = "Australia's capital is Canberra, picked in 1908 to settle the rivalry of Sydney and " \
                 'Melbourne; Parliament moved there in 1927.'
    outcome = compare(ANSWER, paraphrase)

    refute outcome.agreed
    assert_operator outcome.score, :<, AIA::VerificationGate::THRESHOLD
  end

  # A one-word contradiction barely moves the similarity score.
  def test_answers_that_differ_in_one_name_do_not_agree
    outcome = compare(ANSWER, ANSWER.sub('Canberra is', 'Sydney is'))

    refute outcome.agreed
    assert_operator outcome.score, :>=, AIA::VerificationGate::THRESHOLD
  end

  def test_answers_that_differ_in_one_number_do_not_agree
    refute compare(ANSWER, ANSWER.sub('1927', '1928')).agreed
  end

  def test_a_lower_threshold_is_honoured
    paraphrase = ANSWER.sub('compromise', 'middle ground')

    refute compare(ANSWER, paraphrase, threshold: 0.5).agreed # new words still disagree
    assert compare(ANSWER, "#{ANSWER} #{ANSWER}", threshold: 0.5).agreed
  end

  # robot_lab turns a robot's exception into an "Error: ..." reply with no
  # raw response; two identical error replies are not agreement.
  def test_error_replies_are_not_compared
    error = RobotLab::RobotResult.new(robot_name: 'verifier-a',
                                      output: [RobotLab::TextMessage.new(role: 'assistant', content: 'Error: boom')])

    outcome = AIA::VerificationGate.compare(error, error)

    refute outcome.agreed
    assert_nil outcome.score
  end

  def test_missing_or_empty_answers_are_not_compared
    assert_nil AIA::VerificationGate.compare(nil, answer(ANSWER)).score
    assert_nil compare(ANSWER, '   ').score
  end

  # Without the classifier gem RobotLab::Convergence raises DependencyError.
  def test_an_unavailable_scorer_means_reconcile
    scorer = stub
    scorer.stubs(:similarity).raises(RobotLab::DependencyError, 'classifier missing')

    outcome = compare(ANSWER, ANSWER, scorer: scorer)

    refute outcome.agreed
    assert_nil outcome.score
  end

  # --- call (the network step) ----------------------------------------------------

  def gate(**) = AIA::VerificationGate.new(answers: %i[a b], branch: :reconcile, **)

  def flow(text_a, text_b)
    SimpleFlow::Result.new(:value, context: { a: answer(text_a), b: answer(text_b) })
  end

  def test_call_leaves_the_branch_dormant_when_the_answers_agree
    step = gate
    result = flow(ANSWER, ANSWER)

    assert_same result, step.call(result)
    assert step.outcome.agreed
  end

  def test_call_activates_the_branch_when_the_answers_differ
    step = gate

    assert_equal [:reconcile], step.call(flow(ANSWER, 'Something else entirely, at some length.')).activated_steps
    refute step.outcome.agreed
  end

  def test_call_activates_the_branch_when_anything_fails
    scorer = stub
    scorer.stubs(:similarity).returns(1.0)
    step = gate(scorer: scorer)
    result = flow(ANSWER, ANSWER)
    result.context.stubs(:values_at).raises(RuntimeError, 'boom')

    assert_equal [:reconcile], step.call(result).activated_steps
    assert_nil step.outcome.score
  end

  def test_a_new_gate_has_no_outcome
    assert_nil gate.outcome
    assert_equal 'verification-gate', gate.name
  end

  # --- the /verify network ---------------------------------------------------------

  # Real robots that answer +replies+ by name and count their calls. Each
  # robot named in +guards+ gets those robot_lab options (a token budget);
  # every robot is taught +learnings+.
  def stub_robots(replies, asked, guards: {}, learnings: [])
    @build_robot = AIA::RobotFactory.method(:build_robot)
    AIA::RobotFactory.stubs(:build_run_config).returns(RobotLab::RunConfig.new)
    AIA::ToolLoader.stubs(:filtered_tools).returns([])
    AIA::RobotFactory.stubs(:mcp_servers).returns([])
    AIA::RobotFactory.define_singleton_method(:build_robot) do |_model, name:, **|
      RobotLab.build(name: name, model: 'gpt-4o-mini', system_prompt: 'Be brief.', **guards.fetch(name, {})).tap do |bot|
        learnings.each { bot.learn(it) }
        bot.define_singleton_method(:ask) do |prompt = nil, *, **|
          asked << name
          chat.add_message(role: :user, content: prompt.to_s)
          RubyLLM::Message.new(role: :assistant, content: replies.fetch(name), input_tokens: 10, output_tokens: 5,
                               model: 'gpt-4o-mini').tap { chat.add_message(it) }
        end
      end
    end
  end

  def run_verification(replies, **robot_setup)
    asked = []
    stub_robots(replies, asked, **robot_setup)
    config = OpenStruct.new(models: [OpenStruct.new(name: 'gpt-4o-mini')])
    gate = AIA::VerificationNetwork.gate
    result = AIA::VerificationNetwork.build(config, gate: gate).run(message: 'What is the capital of Australia?')
    [result, gate.outcome, asked]
  ensure
    AIA::RobotFactory.define_singleton_method(:build_robot, @build_robot)
  end

  def test_agreeing_verifiers_skip_the_reconciler_request
    result, outcome, asked = run_verification({ 'verifier-a' => ANSWER, 'verifier-b' => ANSWER, 'reconciler' => 'R' })

    assert outcome.agreed
    assert_equal %w[verifier-a verifier-b], asked.sort
    refute result.context.key?(:reconciler)
  end

  def test_differing_verifiers_are_reconciled
    replies = { 'verifier-a' => ANSWER, 'verifier-b' => ANSWER.sub('Canberra is', 'Sydney is'),
                'reconciler' => 'Canberra.' }
    result, outcome, asked = run_verification(replies)

    refute outcome.agreed
    assert_equal %w[reconciler verifier-a verifier-b], asked.sort
    assert_equal 'Canberra.', result.context[:reconciler].reply
  end

  # A verifier that crossed its budget is shielded into an "Error: ..."
  # result by the network; the answer its last call paid for is counted in
  # /cost but is not compared, so the reconciler runs.
  def test_a_verifier_stopped_by_its_budget_is_not_compared
    replies = { 'verifier-a' => ANSWER, 'verifier-b' => ANSWER, 'reconciler' => 'Canberra.' }
    result, outcome, asked = run_verification(replies, guards: { 'verifier-b' => { token_budget: 10 } })

    refute outcome.agreed
    assert_nil outcome.score
    assert_includes asked, 'reconciler'
    assert_match(/\AError: /, result.context[:'verifier-b'].reply)
  end

  # robot_lab puts the learnings in front of the request, never in the
  # reply, so verifiers with learnings are compared on their answers alone.
  def test_verifiers_with_learnings_compare_their_answers_alone
    replies = { 'verifier-a' => ANSWER, 'verifier-b' => ANSWER, 'reconciler' => 'R' }
    result, outcome, = run_verification(replies, learnings: ['Answer in one sentence.'])

    assert outcome.agreed
    assert_equal ANSWER, result.context[:'verifier-a'].reply
  end

  def test_without_a_gate_the_reconciler_always_runs
    asked = []
    stub_robots({ 'verifier-a' => ANSWER, 'verifier-b' => ANSWER, 'reconciler' => 'R' }, asked)
    config = OpenStruct.new(models: [OpenStruct.new(name: 'gpt-4o-mini')])

    AIA::VerificationNetwork.build(config).run(message: 'q')

    assert_includes asked, 'reconciler'
  ensure
    AIA::RobotFactory.define_singleton_method(:build_robot, @build_robot)
  end
end
