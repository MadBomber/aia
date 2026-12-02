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
# RobotGuard recognizes these errors, describes them in one line, and repairs
# the robot where it can. Other InferenceErrors are not guard errors.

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

    # After a ToolLoopError the robot's chat ends in a tool call with no
    # result, which most providers reject on the next request; clearing the
    # history (system prompt kept) makes the robot usable again.
    #
    # @param error [Exception]
    # @param robot [RobotLab::Robot, nil]
    # @return [Object, nil] the robot when its history was cleared, else nil
    def recover!(error, robot)
      return nil unless kind(error) == :tool_loop && robot.respond_to?(:clear_messages)

      robot.clear_messages
      robot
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
    # @param cleared [Boolean] whether #recover! cleared the robot's history
    # @return [String]
    def notice(error, robot, cleared:)
      name = robot.respond_to?(:name) ? robot.name : 'A robot'
      "#{name}: #{describe(error, robot)}. #{advice(error, name, cleared)}"
    end

    def advice(error, name, cleared)
      return "Raise robot.#{budget_key(error)} with /config, then /model to rebuild the crew." if kind(error) == :budget
      return "#{name}'s conversation history was cleared so it can keep working." if cleared

      'Clear its conversation (/clear) before using it again.'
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
