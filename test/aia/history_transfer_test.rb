# frozen_string_literal: true

# test/aia/history_transfer_test.rb

require_relative '../test_helper'

class HistoryTransferTest < Minitest::Test
  Message = Struct.new(:role, :content)
  Reply   = Struct.new(:reply)

  # A robot double: records every run and answers with a fixed reply.
  class FakeRobot
    attr_reader :runs, :replaced
    attr_accessor :messages, :budget_ledger

    def initialize(messages = [], reply: "summary text")
      @messages = messages
      @reply    = reply
      @runs     = []
    end

    def name = "Tobor"

    # [role, content] pairs, as Robot#replace_messages was given them.
    def replace_messages(list)
      @replaced = list.map { |m| m.is_a?(Hash) ? [m[:role], m[:content]] : [m.role, m.content] }
      self
    end

    def run(prompt, **opts)
      @runs << [prompt, opts]
      Reply.new(@reply)
    end
  end

  # A network double exposing the RobotLab::Runnable crew/chief interface.
  class FakeNetwork
    attr_reader :crew

    def initialize(*robots) = @crew = robots
    def chief = @crew.first
  end

  NO_TOOLS = { mcp: :none, tools: :none }.freeze

  def msg(role, content) = Message.new(role, content)

  # ---------------------------------------------------------------------------
  # mode_for
  # ---------------------------------------------------------------------------

  def test_mode_for_defaults_to_summarize_when_unset
    assert_equal :summarize, AIA::HistoryTransfer.mode_for(OpenStruct.new(model_switch_history: nil))
  end

  def test_mode_for_defaults_to_summarize_without_config
    assert_equal :summarize, AIA::HistoryTransfer.mode_for(nil)
  end

  def test_mode_for_reads_configured_mode
    assert_equal :clean,  AIA::HistoryTransfer.mode_for(OpenStruct.new(model_switch_history: "clean"))
    assert_equal :replay, AIA::HistoryTransfer.mode_for(OpenStruct.new(model_switch_history: " Replay "))
  end

  def test_mode_for_falls_back_on_unknown_mode
    assert_equal :summarize, AIA::HistoryTransfer.mode_for(OpenStruct.new(model_switch_history: "bogus"))
  end

  # ---------------------------------------------------------------------------
  # conversation / recipients
  # ---------------------------------------------------------------------------

  def test_conversation_keeps_only_non_empty_user_and_assistant_turns
    robot = FakeRobot.new([msg(:system, "sys"), msg(:user, "hi"), msg(:tool, "x"),
                           msg(:assistant, "  "), msg(:assistant, "hello")])

    assert_equal %w[hi hello], AIA::HistoryTransfer.conversation(robot).map(&:content)
  end

  def test_conversation_reads_the_network_chief
    chief = FakeRobot.new([msg(:user, "from chief")])
    other = FakeRobot.new([msg(:user, "from other")])

    assert_equal ["from chief"], AIA::HistoryTransfer.conversation(FakeNetwork.new(chief, other)).map(&:content)
  end

  def test_conversation_empty_without_messages
    assert_empty AIA::HistoryTransfer.conversation(Object.new)
    assert_empty AIA::HistoryTransfer.conversation(nil)
  end

  def test_recipients_is_the_crew_for_a_network
    a = FakeRobot.new
    b = FakeRobot.new

    assert_equal [a, b], AIA::HistoryTransfer.recipients(FakeNetwork.new(a, b))
  end

  def test_recipients_is_the_robot_itself
    robot = FakeRobot.new

    assert_equal [robot], AIA::HistoryTransfer.recipients(robot)
  end

  # ---------------------------------------------------------------------------
  # replay_history
  # ---------------------------------------------------------------------------

  def test_replay_history_replays_user_turns_in_order
    old = FakeRobot.new([msg(:user, "first"), msg(:assistant, "reply"), msg(:user, "second")])
    new_robot = FakeRobot.new

    AIA::HistoryTransfer.replay_history(old, new_robot)

    assert_equal [["first", NO_TOOLS], ["second", NO_TOOLS]], new_robot.runs
  end

  def test_replay_history_replays_to_every_crew_member
    old = FakeNetwork.new(FakeRobot.new([msg(:user, "hello")]))
    a = FakeRobot.new
    b = FakeRobot.new

    AIA::HistoryTransfer.replay_history(old, FakeNetwork.new(a, b))

    assert_equal [["hello", NO_TOOLS]], a.runs
    assert_equal [["hello", NO_TOOLS]], b.runs
  end

  def test_replay_history_noop_without_history
    new_robot = FakeRobot.new

    AIA::HistoryTransfer.replay_history(FakeRobot.new, new_robot)
    AIA::HistoryTransfer.replay_history(Object.new, new_robot)

    assert_empty new_robot.runs
  end

  def test_replay_history_failure_carries_the_turns_over
    old = FakeRobot.new([msg(:user, "hi"), msg(:assistant, "hello")])
    broken = FakeRobot.new([msg(:system, "You are new.")])
    def broken.run(*, **) = raise(StandardError, "something broke")

    _, err = capture_io { AIA::HistoryTransfer.replay_history(old, broken) }

    assert_equal "Note: Replaying the conversation failed (something broke); " \
                 "carried the 2 earlier messages over as alternating text turns.\n", err
    assert_equal [[:system, "You are new."], [:user, "hi"], [:assistant, "hello"]], broken.replaced
  end

  # /cost labels the runs a /model history transfer makes.
  class PurposeRobot < FakeRobot
    def purposes = @purposes ||= []

    def run(prompt, **opts)
      purposes << AIA::RunPurpose.current
      super
    end
  end

  def test_replayed_runs_are_labelled_model_replay
    new_robot = PurposeRobot.new

    AIA::HistoryTransfer.replay_history(FakeRobot.new([msg(:user, "one"), msg(:user, "two")]), new_robot)

    assert_equal %w[model_replay model_replay], new_robot.purposes
    assert_nil AIA::RunPurpose.current
  end

  def test_summary_and_injection_runs_are_labelled_model_summary
    old = PurposeRobot.new([msg(:user, "hi")])
    new_robot = PurposeRobot.new

    AIA::HistoryTransfer.summarize_history(old, new_robot)

    assert_equal %w[model_summary], old.purposes
    assert_equal %w[model_summary], new_robot.purposes
    assert_nil AIA::RunPurpose.current
  end

  # ---------------------------------------------------------------------------
  # summarize_history
  # ---------------------------------------------------------------------------

  def test_summarize_history_asks_the_old_chief_for_a_summary
    old = FakeRobot.new([msg(:user, "user turn"), msg(:assistant, "assistant reply")])

    AIA::HistoryTransfer.summarize_history(old, FakeRobot.new)

    prompt, opts = old.runs.first
    assert_match(/Summarize this conversation/, prompt)
    assert_match(/user: user turn/, prompt)
    assert_match(/assistant: assistant reply/, prompt)
    assert_equal NO_TOOLS, opts
  end

  def test_summarize_history_injects_the_summary_into_every_crew_member
    old = FakeNetwork.new(FakeRobot.new([msg(:user, "hi")], reply: "the gist"))
    a = FakeRobot.new
    b = FakeRobot.new

    AIA::HistoryTransfer.summarize_history(old, FakeNetwork.new(a, b))

    expected = [["Context from previous conversation: the gist", NO_TOOLS]]
    assert_equal expected, a.runs
    assert_equal expected, b.runs
  end

  def test_summarize_history_uses_to_s_when_summary_lacks_reply
    old = FakeRobot.new([msg(:user, "hi")])
    def old.run(*, **) = "plain string"
    new_robot = FakeRobot.new

    AIA::HistoryTransfer.summarize_history(old, new_robot)

    assert_equal "Context from previous conversation: plain string", new_robot.runs.first.first
  end

  def test_summarize_history_noop_without_history
    old = FakeRobot.new([msg(:system, "sys only")])
    new_robot = FakeRobot.new

    AIA::HistoryTransfer.summarize_history(old, new_robot)
    AIA::HistoryTransfer.summarize_history(Object.new, new_robot)

    assert_empty old.runs
    assert_empty new_robot.runs
  end

  def test_summarize_history_failure_carries_the_turns_over
    old = FakeRobot.new([msg(:user, "hi"), msg(:assistant, "hello")])
    def old.run(*, **) = raise(StandardError, "summarize broke")
    new_robot = FakeRobot.new([msg(:system, "You are new.")])

    _, err = capture_io { AIA::HistoryTransfer.summarize_history(old, new_robot) }

    assert_includes err, "Note: Summarizing the conversation failed (summarize broke); carried the 2 earlier messages"
    assert_equal [[:system, "You are new."], [:user, "hi"], [:assistant, "hello"]], new_robot.replaced
  end

  def test_summarize_history_skips_an_old_chief_with_no_budget_left
    old = FakeRobot.new([msg(:user, "hi"), msg(:assistant, "hello")])
    old.budget_ledger = RobotLab::Budget::Ledger.new(limits: { tokens: 10 }, consumed: { tokens: 25 })
    a = FakeRobot.new
    b = FakeRobot.new

    _, err = capture_io { AIA::HistoryTransfer.summarize_history(old, FakeNetwork.new(a, b)) }

    assert_empty old.runs
    assert_equal "Note: Tobor has no budget left to summarize the conversation; " \
                 "carried the 2 earlier messages over as alternating text turns.\n", err
    assert_equal [[:user, "hi"], [:assistant, "hello"]], a.replaced
    assert_equal a.replaced, b.replaced
    assert_empty a.runs
  end

  # ---------------------------------------------------------------------------
  # exhausted? / carry_over
  # ---------------------------------------------------------------------------

  def test_exhausted
    robot = FakeRobot.new
    refute AIA::HistoryTransfer.exhausted?(robot)
    refute AIA::HistoryTransfer.exhausted?(Object.new)

    robot.budget_ledger = RobotLab::Budget::Ledger.new(limits: { tokens: 10, cost: 1.0 }, consumed: { tokens: 5 })
    refute AIA::HistoryTransfer.exhausted?(robot)

    robot.budget_ledger = RobotLab::Budget::Ledger.new(limits: { tokens: 10, cost: 1.0 }, consumed: { cost: 1.0 })
    assert AIA::HistoryTransfer.exhausted?(robot)
  end

  def test_carry_over_without_turns_does_nothing
    new_robot = FakeRobot.new

    _, err = capture_io { AIA::HistoryTransfer.carry_over(nil, new_robot, "why") }

    assert_empty err
    assert_nil new_robot.replaced
  end

  def test_carry_turns_skips_a_robot_without_replace_messages
    assert_nil AIA::HistoryTransfer.carry_turns(Object.new, [msg(:user, "hi")])
  end

  def test_summarize_history_uses_the_continuation_summary_prompt
    old = FakeRobot.new([msg(:user, "user turn")])

    AIA::HistoryTransfer.summarize_history(old, FakeRobot.new)

    assert old.runs.first.first.start_with?(AIA::HistoryTransfer::SUMMARY_INSTRUCTIONS)
  end

  # ---------------------------------------------------------------------------
  # summary_prompt / transcript
  # ---------------------------------------------------------------------------

  def test_summary_prompt_is_written_for_the_assistant
    prompt = AIA::HistoryTransfer.summary_prompt("user: hi")

    assert_includes prompt, "Write it for yourself, not for the user."
    %w[goals decisions constraints preferences paths questions next].each { assert_includes prompt, it }
    assert_includes prompt, "no preamble"
    assert_includes prompt, "no markdown code fences"
    assert prompt.end_with?("Conversation:\nuser: hi")
    refute_includes prompt, "extra attention"
  end

  def test_summary_prompt_gives_focus_words_extra_attention
    prompt = AIA::HistoryTransfer.summary_prompt("user: hi", %w[database migrations])

    assert_includes prompt, "Give extra attention to anything about: database migrations\n\nConversation:"
  end

  def test_transcript_lists_role_and_content
    assert_equal "user: a\nassistant: b", AIA::HistoryTransfer.transcript([msg(:user, "a"), msg(:assistant, "b")])
  end

  # --- alternating ---

  def turn(role, content) = { role: role, content: content }

  def test_alternating_drops_a_question_answered_only_by_tool_calls
    turns = [turn(:user, 'list files'), turn(:user, 'thanks, now sort them'), turn(:assistant, 'sorted')]
    assert_equal [turn(:user, 'thanks, now sort them'), turn(:assistant, 'sorted')], AIA::HistoryTransfer.alternating(turns)
  end

  def test_alternating_joins_text_written_before_tool_calls_with_the_answer
    turns = [turn(:user, 'q'), turn(:assistant, 'Let me look.'), turn(:assistant, 'Found it.')]
    assert_equal [turn(:user, 'q'), turn(:assistant, "Let me look.\n\nFound it.")], AIA::HistoryTransfer.alternating(turns)
  end

  def test_alternating_drops_a_leading_answer_and_a_trailing_question
    turns = [turn(:assistant, 'orphan'), turn(:user, 'q'), turn(:assistant, 'a'), turn(:user, 'unanswered')]
    assert_equal [turn(:user, 'q'), turn(:assistant, 'a')], AIA::HistoryTransfer.alternating(turns)
  end

  def test_alternating_of_nothing
    assert_empty AIA::HistoryTransfer.alternating([])
  end

  def test_carry_over_alternates_the_carried_turns
    old = [msg(:user, 'list'), msg(:user, 'sort'), msg(:assistant, 'done')]
    new_robot = FakeRobot.new([msg(:system, 'S')])
    _, err = capture_io { AIA::HistoryTransfer.carry_over(old, new_robot, 'why') }
    assert_equal [[:system, 'S'], [:user, 'sort'], [:assistant, 'done']], new_robot.replaced
    assert_includes err, 'carried the 2 earlier messages'
  end

  def test_carry_over_names_a_trailing_question_it_left_out
    old = [msg(:user, 'q'), msg(:assistant, 'a'), msg(:user, "what\n about   this?")]
    new_robot = FakeRobot.new([msg(:system, 'S')])
    _, err = capture_io { AIA::HistoryTransfer.carry_over(old, new_robot, 'why') }
    assert_equal [[:system, 'S'], [:user, 'q'], [:assistant, 'a']], new_robot.replaced
    assert_equal "Note: why; carried the 2 earlier messages over as alternating text turns. The last question had no " \
                 "answer and was not carried over: \"what about this?\"; ask it again if you still need it.\n", err
  end

  def test_alternate_reports_the_trailing_question
    carried = AIA::HistoryTransfer.alternate([turn(:user, 'q'), turn(:assistant, 'a'), turn(:user, 'left')])
    assert_equal [turn(:user, 'q'), turn(:assistant, 'a')], carried.turns
    assert_equal 'left', carried.unanswered
  end

  def test_alternate_without_a_trailing_question
    assert_nil AIA::HistoryTransfer.alternate([turn(:user, 'q'), turn(:assistant, 'a')]).unanswered
  end

  def test_carried_note_without_an_unanswered_question
    carried = AIA::HistoryTransfer::Carried.new(turns: [1, 2], unanswered: nil)
    assert_equal 'carried the 2 earlier messages over as alternating text turns.', AIA::HistoryTransfer.carried_note(carried)
  end

  def test_unanswered_note_trims_a_long_question
    note = AIA::HistoryTransfer.unanswered_note('x' * 200)
    assert_includes note, "\"#{'x' * 77}...\""
    refute_includes note, 'x' * 78
  end

  def test_unanswered_note_keeps_a_question_of_exactly_the_quote_length
    assert_includes AIA::HistoryTransfer.unanswered_note('y' * 80), "\"#{'y' * 80}\""
  end
end
