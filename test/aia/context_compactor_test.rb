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

  # A tool round about sourdough: the user's request, the tool call, its
  # result and the answer. The topic differs from the rest, so relevance
  # compression drops the request and the answer but keeps the tool traffic.
  TOOL_ROUND = [
    [:user, 'Read my sourdough bread notes file about the starter please'],
    [:assistant, '', { 'call_1' => RubyLLM::ToolCall.new(id: 'call_1', name: 'read_file', arguments: { path: 'bread.md' }) }],
    [:tool, 'starter: 100g flour 100g water', 'call_1'],
    [:assistant, 'Your sourdough starter notes say equal flour and water by weight.']
  ].freeze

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

    assert_equal %i[system user assistant], tobor.messages.map(&:role)
    assert_equal 'Be brief.', tobor.messages.first.content
    assert_equal "Summary of the conversation so far:\n\ncondensed", tobor.messages[1].content
    assert_equal AIA::ContextCompactor::SUMMARY_ACK, tobor.messages.last.content
    assert_equal 1, @prompts.size
    assert_includes @prompts.first, 'user: Tell me about baking sourdough'
    assert_includes report, 'Replaced the conversation with a summary.'
    assert_includes report, 'Tobor: 13 → 3 messages'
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

  # The summarizer's budget runs out part way through a relevance
  # compaction: the message already condensed is kept, the rest of the
  # middling turns are dropped as without a summarizer, the result is
  # applied, and one line says so.
  def test_a_guard_stop_part_way_drops_the_rest_and_says_so
    tobor = robot
    calls = 0
    limited = lambda do |_prompt|
      calls += 1
      raise AIA::CompactionSummarizer::Stopped.new('Token budget reached: 15 tokens used of 10', 'robot.token_budget') if calls > 1

      'condensed'
    end

    report = compactor([tobor], summarizer: limited).call([])

    assert_equal 2, calls
    assert_equal 8, tobor.messages.size
    assert_equal(1, tobor.messages.count { it.content == 'condensed' })
    assert_equal 1, @checkpoints
    assert_includes report, 'Tobor: 13 → 8 messages'
    assert_includes report, 'The summarizer hit its limit part way (Token budget reached: 15 tokens used of 10), so the ' \
                            'remaining less relevant turns were dropped instead of condensed. Raise robot.token_budget with /config.'
  end

  def test_a_guard_stop_in_summary_mode_only_suggests_the_setting
    stop = ->(_prompt) { raise AIA::CompactionSummarizer::Stopped.new('Cost budget reached: $0.0200 spent of $0.0100', 'robot.cost_budget') }

    report = compactor([robot], summarizer: stop).call(['--summary'])

    assert report.end_with?('Raise robot.cost_budget with /config.')
  end

  # An empty reply to one condense request drops that message, as
  # HistoryCompressor does with an empty summary; the rest goes ahead.
  def test_an_empty_condensed_reply_drops_that_message_only
    tobor = robot
    calls = 0
    spotty = lambda do |_prompt|
      calls += 1
      raise AIA::CompactionSummarizer::EmptyReply, 'empty' if calls == 1

      'condensed'
    end

    report = compactor([tobor], summarizer: spotty).call([])

    assert_equal 10, tobor.messages.size
    assert_equal(3, tobor.messages.count { it.content == 'condensed' })
    assert_includes report, 'Tobor: 13 → 10 messages'
  end

  def test_an_empty_summary_fails_and_changes_nothing
    tobor = robot
    empty = ->(_prompt) { raise AIA::CompactionSummarizer::EmptyReply, 'the summarizer returned an empty reply' }

    report = compactor([tobor], summarizer: empty).call(['--summary'])

    assert_equal 'Compaction failed, conversation unchanged: AIA::CompactionSummarizer::EmptyReply: ' \
                 'the summarizer returned an empty reply', report
    assert_equal 13, tobor.messages.size
    assert_equal 0, @checkpoints
  end

  def test_a_summarizer_overrun_is_noted_in_the_report
    overrun = summarizer
    overrun.define_singleton_method(:overrun) { 'Token budget reached: 15 tokens used of 10' }

    report = compactor([robot], summarizer: overrun).call(['--summary'])

    assert_includes report, "The summarizer's budget is now spent (Token budget reached: 15 tokens used of 10); " \
                            'its last reply was still used.'
  end

  # A robot whose replace_messages fails: the robots already changed get
  # their old history back, so "unchanged" is true.
  def test_a_failed_apply_is_rolled_back
    tobor = robot
    spark = robot('Spark')
    spark.stubs(:replace_messages).raises(RuntimeError, 'disk full').then.returns(spark)

    report = compactor([tobor, spark]).call([])

    assert_equal 'Compaction failed, conversation unchanged: RuntimeError: disk full', report
    assert_equal 13, tobor.messages.size
    assert_includes tobor.messages[1].content, 'sourdough'
  end

  def test_a_failed_roll_back_is_reported_as_partly_applied
    tobor = robot
    spark = robot('Spark')
    spark.stubs(:replace_messages).raises(RuntimeError, 'disk full')

    report = compactor([tobor, spark]).call([])

    assert_equal 'Compaction failed part way (disk full), and putting the conversations back failed too; ' \
                 '/restore pre-compact brings them back.', report
  end

  # HistoryCompressor keeps a tool round but may drop the user message that
  # asked for it; the compacted history must not open on an assistant tool call.
  def test_relevance_keeps_the_user_message_that_opened_a_kept_tool_round
    tobor = robot(turns: TOOL_ROUND + CONVERSATION.drop(2))

    compactor([tobor], summarizer: nil).call([])

    roles = tobor.messages.map(&:role)
    assert_equal %i[system user assistant tool], roles.first(4)
    assert_includes tobor.messages[1].content, 'sourdough bread notes'
  end

  # --- tool rounds and condensed messages --------------------------------------

  def tool_call(id) = { id => RubyLLM::ToolCall.new(id: id, name: 'read_file', arguments: { path: "#{id}.md" }) }

  def round(id) = [[:assistant, '', tool_call(id)], [:tool, "notes for #{id}", id]]

  def user_texts(bot) = bot.messages.select { it.role == :user }.map { it.content.to_s }

  def refute_user_after_user(bot)
    roles = bot.messages.map(&:role)
    refute(roles.each_cons(2).any? { it == %i[user user] }, "two user messages in a row: #{roles}")
  end

  # The opener of a kept tool round is condensed, after an earlier user
  # message was dropped: the condensed placeholder stands for the opener, so
  # the opener is not put back a second time.
  def test_a_condensed_opener_is_not_restored_again
    tobor = robot(turns: CONVERSATION.first(3) + round('call_1') + CONVERSATION.drop(3))

    compactor([tobor]).call([])

    assert_equal %i[system user assistant tool], tobor.messages.first(4).map(&:role)
    assert_equal 'condensed', tobor.messages[1].content
    refute(user_texts(tobor).any? { it.include?('How do ruby hashes handle') })
    refute(user_texts(tobor).any? { it.include?('sourdough') })
    refute_user_after_user(tobor)
  end

  # The opener is dropped while later messages are condensed: it comes back
  # once, in its place.
  def test_a_dropped_opener_is_restored_once_beside_condensed_messages
    tobor = robot(turns: [CONVERSATION.first] + round('call_1') + CONVERSATION.drop(1))

    compactor([tobor]).call([])

    assert_equal %i[system user assistant tool], tobor.messages.first(4).map(&:role)
    assert_equal(1, user_texts(tobor).count { it.include?('sourdough') })
    refute_user_after_user(tobor)
  end

  # Two tool rounds answer the same request: it is put back once.
  def test_rounds_sharing_an_opener_restore_it_once
    tobor = robot(turns: [CONVERSATION.first] + round('call_1') + round('call_2') + CONVERSATION.drop(1))

    compactor([tobor]).call([])

    assert_equal %i[system user assistant tool assistant tool], tobor.messages.first(6).map(&:role)
    assert_equal(1, user_texts(tobor).count { it.include?('sourdough') })
  end

  # A condensed assistant reply is not taken for the dropped sourdough
  # answer before it, which stays dropped.
  def test_a_condensed_assistant_reply_stands_only_for_its_own_message
    tobor = robot(turns: CONVERSATION.first(3) + round('call_1') + CONVERSATION.drop(3))

    compactor([tobor]).call([])

    assert_equal(2, tobor.messages.count { it.role == :assistant && it.content == 'condensed' })
    refute(tobor.messages.any? { it.content.to_s.include?('Sourdough bread needs') })
    assert_equal 13, tobor.messages.size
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

  # --- the learnings block ---------------------------------------------------------

  def test_relevance_scores_user_messages_without_the_learnings_block
    block = "LEARNINGS FROM PREVIOUS RUNS:\n- Ruby hashes: explain default values, missing keys and default procs.\n\n"
    blocked = CONVERSATION.map { |role, content| [role, role == :user ? "#{block}#{content}" : content] }
    plain   = robot('Plain')
    learned = robot('Learned', turns: blocked)
    compactor = AIA::ContextCompactor.new(robots: { 'Plain' => plain, 'Learned' => learned },
                                          summarizer: nil, checkpoint: -> {})

    compactor.call([])

    assert_equal plain.messages.map(&:content), learned.messages.map(&:content)
    refute(learned.messages.any? { it.content.to_s.include?('Sourdough') }, 'the off-topic turn is still dropped')
  end
end
