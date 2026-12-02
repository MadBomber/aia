# frozen_string_literal: true

# lib/aia/tool_round_repair.rb
#
# When robot_lab's circuit breaker (max_tool_rounds) stops a robot, the
# robot's chat ends with an assistant message whose tool calls never got a
# result. ruby_llm refuses the next request on such a chat
# (Chat#raise_if_pending_tool_calls!), and providers reject one too.
# ToolRoundRepair drops the stopped turn -- the user message that started
# it, its tool rounds and the unanswered calls -- through the robot's public
# replace_messages, keeping the system prompt and every earlier, completed
# turn. Ending on a completed exchange also keeps user and assistant
# messages alternating, which some providers require.

module AIA
  module ToolRoundRepair
    module_function

    # Repair +robot+ after a tool-call limit stopped it.
    #
    # @param robot [RobotLab::Robot, nil]
    # @return [Symbol, nil] :trimmed (stopped turn dropped), :intact
    #   (nothing was unfinished), :cleared (history cleared because the
    #   round could not be dropped), or nil when nothing could be done
    def repair!(robot)
      return clear(robot) unless robot.respond_to?(:messages) && robot.respond_to?(:replace_messages)

      messages = Array(robot.messages)
      start    = stopped_turn_start(messages)
      return :intact unless start

      robot.replace_messages(messages.first(start))
      :trimmed
    rescue StandardError => e
      AIA.logger.warn("Could not drop the unfinished tool round: #{e.class}: #{e.message}")
      clear(robot)
    end

    # Fallback: clear the history (system prompt kept).
    def clear(robot)
      return nil unless robot.respond_to?(:clear_messages)

      robot.clear_messages
      :cleared
    end

    # Index of the user message that began the turn with the unfinished
    # round (the round itself when no user message precedes it), or nil.
    #
    # @param messages [Array<RubyLLM::Message>]
    # @return [Integer, nil]
    def stopped_turn_start(messages)
      round = dangling_round_start(messages)
      return nil unless round

      messages.first(round).rindex { it.respond_to?(:role) && it.role == :user } || round
    end

    # Index of the last assistant message whose tool calls are not all
    # answered by a later tool result, or nil when every call has a result.
    #
    # @param messages [Array<RubyLLM::Message>]
    # @return [Integer, nil]
    def dangling_round_start(messages)
      index = messages.rindex { tool_call_ids(it).any? }
      return nil unless index

      answered = messages.drop(index + 1).filter_map { result_id(it) }
      (tool_call_ids(messages[index]) - answered).empty? ? nil : index
    end

    # The ids of the tool calls an assistant message makes.
    def tool_call_ids(message)
      calls = message.respond_to?(:tool_calls) ? message.tool_calls : nil
      calls.respond_to?(:keys) ? calls.keys : []
    end

    # The tool call a tool-result message answers, or nil.
    def result_id(message)
      id = message.respond_to?(:tool_call_id) ? message.tool_call_id : nil
      id.to_s.empty? ? nil : id
    end
  end
end
