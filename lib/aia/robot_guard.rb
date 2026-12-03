# frozen_string_literal: true

# lib/aia/robot_guard.rb
#
# robot_lab stops a robot when one of its guards trips:
#
#   RobotLab::ToolLoopError   more tool calls in one turn than max_tool_rounds
#   RobotLab::BudgetExceeded  the robot's token/cost budget was already used up,
#                             so the call was refused
#   RobotLab::InferenceError  "Token budget exceeded: ..." / "Cost budget
#                             exceeded: ..." -- the call that just finished
#                             pushed usage over the budget
#
# RobotGuard recognizes these errors, describes them in one line, repairs the
# robot where it can, and recovers the answer of the call that crossed a
# budget. Other InferenceErrors are not guard errors.

module AIA
  module RobotGuard
    # The messages robot_lab's Robot::Budget#enforce_*_budget! raise with.
    BUDGET_OVERRUN = /\A(?:Token|Cost) budget exceeded:/

    module_function

    # @param error [Exception, nil]
    # @return [Symbol, nil] :tool_loop, :budget, or nil for any other error
    def kind(error)
      case error
      when RobotLab::ToolLoopError  then :tool_loop
      when RobotLab::BudgetExceeded then :budget
      when RobotLab::InferenceError then :budget if error.message.match?(BUDGET_OVERRUN)
      end
    end

    def guard_error?(error)
      !kind(error).nil?
    end

    # True for the error robot_lab raises after a call that completed but
    # pushed usage over the budget; the answer is in the robot's chat.
    def overrun?(error)
      error.is_a?(RobotLab::InferenceError) && error.message.match?(BUDGET_OVERRUN)
    end

    # After a ToolLoopError the robot's chat ends in tool calls with no
    # result, which ruby_llm and the providers refuse; ToolRoundRepair drops
    # that unfinished round.
    #
    # @param error [Exception]
    # @param robot [RobotLab::Robot, nil]
    # @return [Symbol, nil] what ToolRoundRepair.repair! did; nil when the
    #   error is not a tool-call limit or there is no robot
    def recover!(error, robot)
      return nil unless kind(error) == :tool_loop && robot

      ToolRoundRepair.repair!(robot)
    end

    # The answer of the call that pushed +robot+ over its budget, as a
    # RobotLab::RobotResult with that call's token counts, so it can be shown
    # and recorded like any other answer. nil for any other error, or when
    # the robot's chat does not end with an assistant answer.
    #
    # @param error [Exception]
    # @param robot [RobotLab::Robot, nil]
    # @return [RobotLab::RobotResult, nil]
    def completed_result(error, robot)
      return nil unless overrun?(error)

      answer = last_answer(robot)
      answer && result_for(robot.name, answer)
    end

    # The robot's final assistant message with text, or nil. A message that
    # asks for tool calls is not an answer, whatever text it carries.
    def last_answer(robot)
      last = robot.respond_to?(:messages) ? Array(robot.messages).last : nil
      return nil unless last.respond_to?(:role) && last.role == :assistant
      return nil if last.respond_to?(:tool_call?) && last.tool_call?

      last.content.to_s.strip.empty? ? nil : last
    end

    # :reek:FeatureEnvy -- reads the answer's text and token counts to rebuild the result
    def result_for(robot_name, answer)
      input, output = token_counts(answer)
      RobotLab::RobotResult.new(
        robot_name: robot_name.to_s,
        output: [RobotLab::TextMessage.new(role: 'assistant', content: answer.content.to_s)],
        raw: answer, input_tokens: input, output_tokens: output
      )
    end

    # [input, output] tokens of a RubyLLM::Message (ruby_llm 2 keeps them
    # under #tokens).
    def token_counts(message)
      tokens = message.respond_to?(:tokens) ? message.tokens : nil
      return [tokens.input.to_i, tokens.output.to_i] if tokens

      [message.input_tokens.to_i, message.output_tokens.to_i]
    end

    # One line saying which guard stopped the robot and, for a budget, how
    # much was used against the limit.
    #
    # @param error [Exception]
    # @param robot [RobotLab::Robot, nil] supplies the budget ledger
    # @return [String]
    def describe(error, robot = nil)
      case kind(error)
      when :tool_loop then "Tool-call limit reached (#{error.message})"
      when :budget    then describe_budget(error, robot)
      else                 "#{error.class}: #{error.message}"
      end
    end

    # The chat-session notice for a guard error: what happened to which
    # robot and what the user can do about it.
    #
    # @param error [Exception]
    # @param robot [RobotLab::Robot, nil]
    # @param recovery [Symbol, nil] what #recover! did
    # @return [String]
    def notice(error, robot, recovery: nil)
      name = robot.respond_to?(:name) ? robot.name : 'A robot'
      "#{name}: #{describe(error, robot)}. #{advice(error, name, recovery)}"
    end

    RECOVERY_ADVICE = {
      trimmed: 'The stopped turn (the last message %s was given and its unfinished tool calls) was removed from its ' \
               'conversation; the rest is kept. Ask again if you still need an answer.',
      intact:  "%s's conversation is unchanged.",
      cleared: "%s's conversation history was cleared so it can keep working."
    }.freeze

    def advice(error, name, recovery)
      return "Raise robot.#{budget_key(error)} with /config, then /model to rebuild the crew." if kind(error) == :budget

      template = RECOVERY_ADVICE[recovery]
      template ? format(template, name) : 'Clear its conversation (/clear) before using it again.'
    end

    # :tokens or :cost, from either form of budget message.
    def dimension(error)
      error.message.match?(/cost/i) ? :cost : :tokens
    end

    def budget_key(error)
      dimension(error) == :cost ? 'cost_budget' : 'token_budget'
    end

    # "Token budget reached: 12,034 tokens used of 10,000" from the robot's
    # ledger; robot_lab's own message (which names both numbers) without one.
    def describe_budget(error, robot)
      dim    = dimension(error)
      ledger = robot.respond_to?(:budget_ledger) ? robot.budget_ledger : nil
      limit  = ledger&.limits&.[](dim)
      return "Budget reached (#{error.message})" unless limit

      used = ledger.consumed[dim]
      return format('Cost budget reached: $%<used>.4f spent of $%<limit>.4f', used: used, limit: limit) if dim == :cost

      "Token budget reached: #{group_digits(used)} tokens used of #{group_digits(limit)}"
    end

    # 12034 -> "12,034"
    def group_digits(number)
      number.to_i.to_s.reverse.scan(/\d{1,3}/).join(',').reverse
    end
  end
end
