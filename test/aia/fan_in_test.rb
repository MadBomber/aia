# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../../lib/aia'
require_relative '../../lib/aia/verification_network'

# Run the task graph and real robots. Only the provider calls are replaced.
class FanInTest < Minitest::Test
  include LLMResultFactory

  QUESTION = 'What did the observers see?'

  def setup
    @config = AIA::Config.new
    @config.models = AIA::Config::TO_MODEL_SPECS.call(%w[openai/gpt-5-mini openai/gpt-5-nano])
    @config.flags.no_mcp = true
    @config.loaded_tools = []
    AIA.stubs(:config).returns(@config)
    AIA::ToolLoader.stubs(:filtered_tools).returns([])
    RobotLab.stubs(:hooks).returns(RobotLab::HookRegistry.new)
    RubyLLM::Provider.any_instance.stubs(:ensure_configured!)
  end

  def teardown
    super
  ensure
    AIA.unstub(:config)
  end

  def test_consensus_sees_the_question_and_every_named_answer
    @config.flags.consensus = true
    network = AIA::RobotFactory.build(@config)
    assert_fan_in(network, :consensus, ['A red kite', 'A blue finch'])
  end

  def test_same_model_mcp_workers_keep_their_distinct_names
    network = AIA::RobotFactory.build_concurrent_mcp_network(@config, [[], [], []])
    assert_fan_in(network, :synthesize, ['North', 'East', 'West'])
  end

  def test_verification_without_a_gate
    assert_fan_in(AIA::VerificationNetwork.build(@config), :reconcile, ['Two birds', 'Three birds'])
  end

  def test_disagreement_activates_reconciliation_with_both_answers
    gate = AIA::VerificationNetwork.gate
    network = AIA::VerificationNetwork.build(@config, gate: gate)
    assert_fan_in(network, :reconcile, ['A train', 'A bicycle'])
  end

  def test_a_provider_error_is_not_passed_to_the_next_model_as_an_answer
    network = AIA::VerificationNetwork.build(@config)
    network.robot(:verify_b).chat.provider.stubs(:complete).raises(StandardError, 'private provider detail')
    reply(network.robot(:verify_a), 'A green car')
    reply(network.robot(:reconcile), 'Done')

    network.run(message: QUESTION)

    prompt = last_question(network.robot(:reconcile))
    refute_includes prompt, 'private provider detail'
    assert_includes prompt, QUESTION
    assert_includes prompt, "### verifier-a\nA green car"
    assert_includes prompt, "### verifier-b\n[no answer]"
  end

  def test_only_named_sources_are_used_and_indentation_survives
    answer = robot_result(input_tokens: 1, output_tokens: 1, reply: "    return 42\n")
    context = { run_params: { message: QUESTION }, first: answer, unrelated: answer }
    result = SimpleFlow::Result.new('last', context: context)
    task = AIA::FanIn.new(->(flow) { flow }, sources: %i[missing first])

    prompt = task.call(result).value

    assert_includes prompt, "### missing\n[no answer]"
    assert_includes prompt, "### first\n    return 42\n"
    refute_includes prompt, 'unrelated'
  end

  private

  def reply(robot, text)
    message = ruby_llm_message(input_tokens: 1, output_tokens: 1, content: text, model_id: robot.model)
    robot.chat.provider.stubs(:complete).returns(message)
  end

  def last_question(robot)
    robot.chat.messages.reverse.find { |message| message.role == :user }.content
  end

  def assert_fan_in(network, task, answers)
    workers = network.crew.first(answers.length)
    workers.zip(answers) { |robot, answer| reply(robot, answer) }
    final = network.robot(task)
    reply(final, 'Done')

    result = network.run(QUESTION, tools: :inherit, mcp: :inherit)

    assert_equal 'Done', result.value.reply
    expected = workers.zip(answers).map { |robot, answer| "### #{robot.name}\n#{answer}" }
    assert_equal "Question:\n#{QUESTION}\n\nAnswers:\n#{expected.join("\n\n")}", last_question(final)
  end
end
