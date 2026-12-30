# frozen_string_literal: true

# lib/aia/tools/task_board_tool.rb
#
# RobotLab::Tool that lets robots manage a shared TrakFlow task board.
# Robots can create tasks for each other, check what's ready, claim
# work, and report completion — all through standard tool-use protocol.

require "json"

module AIA
  # :reek:DataClump -- each execute_<action> dispatch target receives the same LLM tool-call context
  class TaskBoardTool < RobotLab::Tool
    description "Manage a shared task board. Create tasks for other robots, " \
                "check what's ready, claim tasks, and report completion."

    parameter :action, type: :string, required: true,
              description: "One of: create, plan, ready, claim, complete, block, status"
    parameter :title, type: :string,
              description: "Task title (for create/plan actions)"
    parameter :assignee, type: :string,
              description: "Robot name to assign to (for create/claim/ready)"
    parameter :labels, type: :string,
              description: "Comma-separated labels (for create)"
    parameter :blocked_by, type: :string,
              description: "Comma-separated blocker task IDs (for create)"
    parameter :steps, type: :string,
              description: "JSON array of step objects [{title:, assignee:}] (for plan)"
    parameter :task_id, type: :string,
              description: "Task ID (for claim/complete/block)"
    parameter :result, type: :string,
              description: "Result summary (for complete) or reason (for block)"

    # Never auto-discovered onto primary robots. Only Foreman
    # (built by DelegateToForemanTool) receives this tool explicitly.
    def available?
      false
    end

    def execute(action:, **params)
      coordinator = AIA.task_coordinator
      return "Task board unavailable (TrakFlow not initialized)" unless coordinator&.available?

      robot_name = robot&.name || "unknown"

      case action
      when "create"  then execute_create(coordinator, robot_name, params)
      when "plan"    then execute_plan(coordinator, robot_name, params)
      when "ready"   then execute_ready(coordinator, params)
      when "claim"   then execute_claim(coordinator, robot_name, params)
      when "complete" then execute_complete(coordinator, robot_name, params)
      when "block"   then execute_block(coordinator, robot_name, params)
      when "status"  then coordinator.status_summary || "No tasks"
      else
        "Unknown action: #{action}. Use: create, plan, ready, claim, complete, block, status"
      end
    end

    private

    def execute_create(coordinator, robot_name, params)
      task = coordinator.create_task(
        params[:title],
        assignee:   params[:assignee],
        labels:     parse_csv(params[:labels]),
        blocked_by: parse_csv(params[:blocked_by]),
        creator:    robot_name
      )
      task ? "Created [#{task.id}] '#{task.title}'" : "Failed to create task"
    end

    def execute_plan(coordinator, robot_name, params)
      steps = JSON.parse(params[:steps] || "[]", symbolize_names: true)
      result = coordinator.create_plan(
        params[:title], steps: steps, creator: robot_name
      )
      result ? "Plan created with #{result[:steps].size} steps" : "Failed to create plan"
    rescue JSON::ParserError => e
      "Invalid steps JSON: #{e.message}"
    end

    def execute_ready(coordinator, params)
      tasks = coordinator.ready_tasks(robot_name: params[:assignee])
      return "No ready tasks" if tasks.empty?
      tasks.map { |t| "[#{t.id}] #{t.title} (#{t.assignee || 'unassigned'})" }.join("\n")
    end

    def execute_claim(coordinator, robot_name, params)
      id = params[:task_id]
      coordinator.claim_task(id, robot_name) ? "Claimed task #{id}" : "No task with id #{id}"
    end

    def execute_complete(coordinator, robot_name, params)
      task = coordinator.complete_task(
        params[:task_id],
        result:     params[:result] || "Done",
        robot_name: robot_name
      )
      task ? "Completed task #{params[:task_id]}" : "No task with id #{params[:task_id]}"
    end

    def execute_block(coordinator, robot_name, params)
      task = coordinator.block_task(
        params[:task_id],
        reason:     params[:result] || "Blocked",
        robot_name: robot_name
      )
      task ? "Blocked task #{params[:task_id]}" : "No task with id #{params[:task_id]}"
    end

    def parse_csv(value)
      (value || "").split(",").map(&:strip).reject(&:empty?)
    end
  end
end
