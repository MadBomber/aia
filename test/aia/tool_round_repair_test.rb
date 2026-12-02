# frozen_string_literal: true

# test/aia/tool_round_repair_test.rb
#
# After robot_lab's circuit breaker stops a robot mid tool round, its chat
# ends with tool calls that have no result, and ruby_llm refuses the next
# request. These tests use a real RobotLab robot (no LLM call is made) and
# check, through ruby_llm's own Chat#ask_later, that the repaired robot
# accepts a new request.

require_relative '../test_helper'
require_relative '../../lib/aia'

class ToolRoundRepairTest < Minitest::Test
  def setup
    @robot = RobotLab.build(name: 'Tobor', model: 'gpt-4o-mini', system_prompt: 'Be brief.')
  end

  def call(id) = RubyLLM::ToolCall.new(id: id, name: 'lookup', arguments: {})

  def tool_round(*ids)
    RubyLLM::Message.new(role: :assistant, content: '', tool_calls: ids.map { call(it) })
  end

  def result(id) = RubyLLM::Message.new(role: :tool, content: 'ok', tool_call_id: id)

  def add(*messages) = messages.each { @robot.chat.add_message(it) }

  # An earlier, finished turn with a complete tool round, then the turn the
  # breaker stopped: one round fully answered, the next only partly.
  def stopped_conversation
    add(RubyLLM::Message.new(role: :user, content: 'earlier'),
        tool_round('a1'), result('a1'),
        RubyLLM::Message.new(role: :assistant, content: 'earlier answer'),
        RubyLLM::Message.new(role: :user, content: 'loop'),
        tool_round('b1'), result('b1'),
        tool_round('c1', 'c2'), result('c1'))
  end

  def roles = @robot.messages.map(&:role)

  def test_ruby_llm_refuses_a_request_while_tool_calls_are_unanswered
    stopped_conversation

    assert_raises(RubyLLM::PendingToolCallsError) { @robot.chat.ask_later('next') }
  end

  def test_repair_drops_only_the_stopped_turn
    stopped_conversation

    assert_equal :trimmed, AIA::ToolRoundRepair.repair!(@robot)

    # Ends on the earlier, completed exchange: no two user messages in a row next time.
    assert_equal %i[system user assistant tool assistant], roles
    assert_equal 'earlier answer', @robot.messages.last.content
    assert_equal 'Be brief.', @robot.messages.first.content
    @robot.chat.ask_later('next') # no PendingToolCallsError: the robot is usable
    assert_equal 'next', @robot.messages.last.content
  end

  def test_repair_leaves_a_finished_chat_alone
    add(RubyLLM::Message.new(role: :user, content: 'q'), tool_round('a1'), result('a1'))

    assert_equal :intact, AIA::ToolRoundRepair.repair!(@robot)
    assert_equal %i[system user assistant tool], roles
  end

  def test_repair_clears_the_history_when_trimming_fails
    stopped_conversation
    @robot.define_singleton_method(:replace_messages) { |_| raise ArgumentError, 'nope' }

    assert_equal :cleared, AIA::ToolRoundRepair.repair!(@robot)
    assert_equal [:system], roles
  end

  def test_repair_without_a_robot
    assert_nil AIA::ToolRoundRepair.repair!(nil)
    assert_equal :cleared, AIA::ToolRoundRepair.repair!(Struct.new(:x) { def clear_messages = self }.new)
  end

  def test_dangling_round_start
    messages = [tool_round('a1'), result('a1'), tool_round('b1', 'b2'), result('b2')]

    assert_equal 2, AIA::ToolRoundRepair.dangling_round_start(messages)
    assert_nil AIA::ToolRoundRepair.dangling_round_start(messages.first(2))
    assert_nil AIA::ToolRoundRepair.dangling_round_start([])
  end

  def test_stopped_turn_start
    question = RubyLLM::Message.new(role: :user, content: 'q')

    assert_equal 1, AIA::ToolRoundRepair.stopped_turn_start([tool_round('a1'), question, tool_round('b1')])
    assert_equal 0, AIA::ToolRoundRepair.stopped_turn_start([tool_round('b1')])
    assert_nil AIA::ToolRoundRepair.stopped_turn_start([question])
  end
end
