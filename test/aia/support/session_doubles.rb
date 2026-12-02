# frozen_string_literal: true

# test/aia/support/session_doubles.rb
#
# Real RobotLab robots and crews (no LLM call is made to build one) and a
# conversation with tool traffic, shared by the saved-session tests.

require 'tmpdir'

module SessionDoubles
  def build_robot(name: 'Tobor', model: 'gpt-4o-mini', system_prompt: "You are #{name}.")
    RobotLab.build(name: name, model: model, system_prompt: system_prompt)
  end

  # A crew like RobotFactory.build_crew makes, plus optional recruits
  # added afterwards the way Crew.recruit adds them.
  def build_crew(chief, *recruits)
    crew = RobotLab.create_network(name: 'aia-crew') { task chief.name.to_sym, chief, depends_on: :none }
    recruits.each { crew.add_robot(it) }
    crew
  end

  def tool_conversation
    [
      RubyLLM::Message.new(role: :user, content: 'list the files'),
      RubyLLM::Message.new(
        role: :assistant, content: '', model: 'gpt-4o-mini', provider: 'openai',
        tool_calls: { 'call_1' => RubyLLM::ToolCall.new(id: 'call_1', name: 'ls', arguments: { 'path' => '.' }) },
        thinking: 'I should list them', thinking_signature: 'sig', input_tokens: 12, output_tokens: 4,
        finish_reason: :tool_calls
      ),
      RubyLLM::Message.new(role: :tool, content: '{"files":["a.rb"]}', tool_call_id: 'call_1'),
      RubyLLM::Message.new(role: :assistant, content: 'There is one file: a.rb', model: 'gpt-4o-mini',
                           input_tokens: 20, output_tokens: 6, finish_reason: :stop)
    ]
  end

  # Give +robot+ its system prompt followed by +messages+.
  def converse(robot, messages = tool_conversation)
    system = robot.messages.select { it.role == :system }
    robot.replace_messages(system + messages)
    robot
  end

  def with_tmpdir(&)
    Dir.mktmpdir('aia-sessions', &)
  end
end
