# frozen_string_literal: true

# test/aia/context_compactor_test.rb
#
# /compact's strategies on real RobotLab robots. No LLM call is made: the
# robots are never run, and the summarizer is a recording lambda.

require_relative '../test_helper'
require_relative '../../lib/aia'
require_relative 'compaction_fixtures'

class ContextCompactorTest < Minitest::Test
  include CompactionFixtures

  def setup
    @prompts     = []
    @checkpoints = 0
  end

  def summarizer(reply = 'condensed')
    prompts = @prompts
    lambda do |prompt|
      prompts << prompt
      reply
    end
  end

  def compactor(robots, summarizer: self.summarizer)
    AIA::ContextCompactor.new(robots: robots.to_h { [it.name, it] }, summarizer: summarizer,
                              checkpoint: -> { @checkpoints += 1 })
  end

  # --- relevance (default) ----------------------------------------------------

  def test_relevance_drops_off_topic_turns_and_condenses_middling_ones
    tobor = robot

    report = compactor([tobor]).call([])

    assert_equal 11, tobor.messages.size
    refute(tobor.messages.any? { it.content.to_s.include?('sourdough') })
    assert_equal(4, tobor.messages.count { it.content == 'condensed' })
    assert_equal 4, @prompts.size
    assert_equal 1, @checkpoints
    assert_includes report, 'Compacted the conversation by relevance.'
    assert_match(/  Tobor: 13 → 11 messages, ~\d+ → ~\d+ tokens/, report)
    assert_includes report, '/restore pre-compact undoes this.'
  end

  def test_relevance_without_a_summarizer_drops_middling_turns_and_says_so
    tobor = robot

    report = compactor([tobor], summarizer: nil).call([])

    assert_equal 7, tobor.messages.size
    assert_includes report, 'No model was available to summarize, so less relevant turns were dropped.'
  end

  def test_focus_words_reach_the_condense_prompt
    compactor([robot]).call(%w[default procs])

    assert_includes @prompts.first, 'Keep anything about: default procs.'
    assert_includes @prompts.first, "Message:\nHow do ruby hashes"
  end

  def test_short_conversation_is_left_alone_without_a_checkpoint
    tobor = robot(turns: CONVERSATION.first(4))

    report = compactor([tobor]).call([])

    assert_equal 'Nothing to compact: the conversation is short, or all of it is still relevant.', report
    assert_equal 5, tobor.messages.size
    assert_equal 0, @checkpoints
  end

  def test_every_robot_is_compacted_and_unchanged_ones_say_so
    tobor = robot
    spark = robot('Spark', turns: CONVERSATION.first(2))

    report = compactor([tobor, spark]).call([])

    assert_equal 11, tobor.messages.size
    assert_equal 3, spark.messages.size
    assert_includes report, '  Spark: unchanged'
  end

  def test_a_failing_summarizer_leaves_every_robot_untouched
    tobor = robot
    spark = robot('Spark')
    calls = 0
    flaky = lambda do |_prompt|
      calls += 1
      raise AIA::Error, 'model unavailable' if calls > 4

      'condensed'
    end

    report = compactor([tobor, spark], summarizer: flaky).call([])

    assert_equal 'Compaction failed, conversation unchanged: AIA::Error: model unavailable', report
    assert_equal 13, tobor.messages.size
    assert_equal 13, spark.messages.size
    assert_equal 0, @checkpoints
  end

  # --- --summary --------------------------------------------------------------

  def test_summary_replaces_the_conversation_with_one_message
    tobor = robot

    report = compactor([tobor]).call(['--summary'])

    assert_equal %i[system user], tobor.messages.map(&:role)
    assert_equal 'Be brief.', tobor.messages.first.content
    assert_equal "Summary of the conversation so far:\n\ncondensed", tobor.messages.last.content
    assert_equal 1, @prompts.size
    assert_includes @prompts.first, 'user: Tell me about baking sourdough'
    assert_includes report, 'Replaced the conversation with a summary.'
    assert_includes report, 'Tobor: 13 → 2 messages'
  end

  def test_summary_takes_focus_words
    compactor([robot]).call(%w[--summary KeyError fetch])

    assert_includes @prompts.first, 'Give extra attention to anything about: KeyError fetch'
  end

  def test_summary_leaves_a_single_exchange_alone
    tobor = robot(turns: CONVERSATION.first(2))

    report = compactor([tobor]).call(['--summary'])

    assert_equal 'Nothing to compact: the conversation is too short to summarize.', report
    assert_empty @prompts
    assert_equal 0, @checkpoints
  end

  def test_summary_needs_a_summarizer
    tobor = robot

    report = compactor([tobor], summarizer: nil).call(['--summary'])

    assert_match(%r{\AError: /compact --summary needs a model}, report)
    assert_equal 13, tobor.messages.size
  end

  def test_summary_failure_is_one_line_and_changes_nothing
    tobor = robot
    broken = ->(_prompt) { raise RobotLab::BudgetExceeded, 'Token budget exhausted' }

    report = compactor([tobor], summarizer: broken).call(['--summary'])

    assert_equal 1, report.lines.size
    assert_match(/\ACompaction failed, conversation unchanged: /, report)
    assert_equal 13, tobor.messages.size
  end

  def test_a_guard_stop_is_one_line_naming_the_setting_and_the_alternative
    tobor = robot
    stop  = ->(_prompt) { raise AIA::CompactionSummarizer::Stopped.new('Token budget reached: 15 tokens used of 10', 'robot.token_budget') }

    report = compactor([tobor], summarizer: stop).call([])

    assert_equal 'Compaction stopped, conversation unchanged: the summarizer hit its limit ' \
                 '(Token budget reached: 15 tokens used of 10). Raise robot.token_budget with /config, ' \
                 'or use /compact --summary (one request per robot instead of one per condensed message).', report
    assert_equal 13, tobor.messages.size
    assert_equal 0, @checkpoints
  end

  def test_a_guard_stop_in_summary_mode_only_suggests_the_setting
    stop = ->(_prompt) { raise AIA::CompactionSummarizer::Stopped.new('Cost budget reached: $0.0200 spent of $0.0100', 'robot.cost_budget') }

    report = compactor([robot], summarizer: stop).call(['--summary'])

    assert report.end_with?('Raise robot.cost_budget with /config.')
  end

  # --- pieces -----------------------------------------------------------------

  def test_change_detects_a_same_size_history_with_new_messages
    a = Struct.new(:content).new('a')
    b = Struct.new(:content).new('b')

    refute AIA::ContextCompactor::Change.new(name: 'x', before: [a], after: [a]).changed?
    assert AIA::ContextCompactor::Change.new(name: 'x', before: [a], after: [b]).changed?
    assert AIA::ContextCompactor::Change.new(name: 'x', before: [a, b], after: [a]).changed?
  end

  def test_condense_prompt_without_focus
    prompt = compactor([]).condense_prompt('some text', [])

    refute_includes prompt, 'Keep anything about'
    assert prompt.end_with?("Message:\nsome text")
  end
end
