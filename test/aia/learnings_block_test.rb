# frozen_string_literal: true

# test/aia/learnings_block_test.rb
#
# LearningsBlock takes robot_lab's learnings block off a stored user message.
# The first test shows the block really is stored: a real robot runs with a
# learning, its chat's completion is stubbed (no LLM call), and the user
# message in its conversation starts with the block.

require_relative '../test_helper'
require_relative '../../lib/aia'

class LearningsBlockTest < Minitest::Test
  BLOCK = "LEARNINGS FROM PREVIOUS RUNS:\n- Answer in metric units.\n- Be brief.\n\n"

  def setup
    RobotLab.stubs(:hooks).returns(RobotLab::HookRegistry.new)
  end

  def test_robot_lab_stores_the_block_in_the_conversation
    robot = RobotLab.build(name: 'Tobor', model: 'gpt-4o-mini', system_prompt: 'Be brief.')
    robot.learn('Answer in metric units.')
    robot.chat.define_singleton_method(:complete) do |*, **, &|
      add_message(role: :assistant, content: 'About 470 km.')
    end

    robot.run('How far is it to Lyon?', mcp: :none, tools: :none)

    stored = robot.messages.find { it.role == :user }.content

    assert stored.start_with?(AIA::LearningsBlock::HEADER)
    assert_equal 'How far is it to Lyon?', AIA::LearningsBlock.strip(stored)
  end

  def test_strip_removes_only_a_leading_block
    assert_equal "How far?\n\nTwo paragraphs.", AIA::LearningsBlock.strip("#{BLOCK}How far?\n\nTwo paragraphs.")
    assert_equal "Quote: #{BLOCK}x", AIA::LearningsBlock.strip("Quote: #{BLOCK}x")
    assert_equal 'plain', AIA::LearningsBlock.strip('plain')
  end

  def test_strip_leaves_other_content_alone
    content = Object.new

    assert_same content, AIA::LearningsBlock.strip(content)
    assert_nil AIA::LearningsBlock.strip(nil)
  end

  def test_strip_message_rebuilds_a_user_message
    stripped = AIA::LearningsBlock.strip_message(RubyLLM::Message.new(role: :user, content: "#{BLOCK}How far?"))

    assert_equal :user, stripped.role
    assert_equal 'How far?', stripped.content
  end

  def test_strip_message_keeps_other_messages
    plain     = RubyLLM::Message.new(role: :user, content: 'How far?')
    assistant = RubyLLM::Message.new(role: :assistant, content: "#{BLOCK}echo")

    assert_same plain, AIA::LearningsBlock.strip_message(plain)
    assert_same assistant, AIA::LearningsBlock.strip_message(assistant)
    assert_equal 'raw', AIA::LearningsBlock.strip_message('raw')
  end
end
