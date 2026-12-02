# frozen_string_literal: true

# lib/aia/history_transfer.rb
#
# Stateless module for transferring conversation history between robots.
# Extracted from RobotFactory to isolate the history transfer concern.
#
# Both arguments may be a single RobotLab::Robot or a RobotLab::Network (the
# interactive session always runs a crew). History is read from the old
# runnable's chief — the robot the user has been talking to — and carried to
# every member of the new crew.

module AIA
  module HistoryTransfer
    MODES        = %i[clean replay summarize].freeze
    DEFAULT_MODE = :summarize

    # What a continuation summary must hold. Shared by model switches and
    # /compact --summary.
    SUMMARY_INSTRUCTIONS = <<~TEXT
      Summarize this conversation so that you, the assistant, can carry it on without the original messages. Write it for yourself, not for the user.

      Capture:
      - the user's goals and what they are working on
      - decisions made, and the reasons given for them
      - constraints and requirements
      - the user's stated preferences (style, tools, conventions)
      - important file paths, names, identifiers, commands and values, exactly as written
      - open questions and unfinished work
      - the best next steps

      Write the summary itself and nothing else: no preamble, no closing remarks, no markdown code fences. Do not mention that this is a summary or that the conversation was shortened.
    TEXT

    module_function

    # The history mode configured for model switches (config.model_switch_history),
    # falling back to DEFAULT_MODE when it is unset or not a known mode.
    #
    # @param config [AIA::Config, nil]
    # @return [Symbol] one of MODES
    def mode_for(config)
      value = config.respond_to?(:model_switch_history) ? config.model_switch_history : nil
      mode  = value.to_s.strip.downcase.to_sym
      MODES.include?(mode) ? mode : DEFAULT_MODE
    end

    # The user/assistant turns of +runnable+'s chief, oldest first. System
    # prompts and tool traffic are left out: they belong to the old robot.
    #
    # @param runnable [RobotLab::Robot, RobotLab::Network, nil]
    # @return [Array<RubyLLM::Message>]
    def conversation(runnable)
      chief = chief_of(runnable)
      return [] unless chief.respond_to?(:messages)

      Array(chief.messages).select do |msg|
        msg.respond_to?(:role) && %i[user assistant].include?(msg.role) && !msg.content.to_s.strip.empty?
      end
    end

    # The robot whose conversation the user sees: a network's chief, or the robot itself.
    def chief_of(runnable)
      runnable.respond_to?(:chief) ? runnable.chief : runnable
    end

    # The robots that should receive the transferred history.
    #
    # @param runnable [RobotLab::Robot, RobotLab::Network]
    # @return [Array<RobotLab::Robot>]
    def recipients(runnable)
      runnable.respond_to?(:crew) ? Array(runnable.crew) : [runnable]
    end

    # Replay conversation history from an old robot to a new one.
    #
    # Performance: O(N) API calls per recipient, where N = number of user
    # messages. Each user message triggers a full LLM round-trip on the new
    # model. MCP/tools are disabled during replay to avoid side effects.
    # The learnings block robot_lab put in front of each user message is
    # taken off: the new robot puts its own in front again.
    # If the replay fails part way, the turns are carried over as they were
    # (see #carry_over), so the conversation is never dropped. /cost labels
    # the replayed runs 'model_replay'.
    def replay_history(old_robot, new_robot)
      turns      = conversation(old_robot)
      user_turns = turns.select { it.role == :user }
      return if user_turns.empty?

      RunPurpose.during('model_replay') { recipients(new_robot).each { replay_turns(it, user_turns) } }
    rescue StandardError => e
      carry_over(turns, new_robot, "Replaying the conversation failed (#{e.message})")
    end

    # Send each of +turns+ to +robot+ again, without the learnings block.
    def replay_turns(robot, turns)
      turns.each { robot.run(LearningsBlock.strip(it.content.to_s), mcp: :none, tools: :none) }
    end

    # Summarize conversation history and inject into new robot.
    #
    # Performance: one summary call on the old model, plus one injection call
    # per recipient, regardless of conversation length. Faster than :replay
    # for conversations with >2 turns, but loses per-turn context fidelity.
    #
    # The summary is asked of the old chief. When its token or cost budget
    # is used up it would refuse, so the turns are carried over as they were
    # without asking; the same happens when the summary fails. A guard stop
    # of the old chief here is not reported with GuardMonitor's usual advice
    # ("/model to rebuild the crew"): the crew is being rebuilt right now.
    # /cost labels the summary and injection runs 'model_summary'.
    def summarize_history(old_robot, new_robot)
      turns = conversation(old_robot)
      return if turns.empty?

      chief = chief_of(old_robot)
      return carry_over(turns, new_robot, "#{chief.name} has no budget left to summarize the conversation") if exhausted?(chief)

      RunPurpose.during('model_summary') { inject_summary(summarize(chief, turns), new_robot) }
    rescue StandardError => e
      GuardMonitor.withdraw(e)
      carry_over(turns, new_robot, "Summarizing the conversation failed (#{e.message})")
    end

    # The old chief's continuation summary of +turns+ (see #summary_prompt).
    # When writing it is what pushed the old chief over its budget, the
    # summary was still written: use it.
    def summarize(chief, turns)
      summary = ask_for_summary(chief, summary_prompt(transcript(turns)))
      summary.respond_to?(:reply) ? summary.reply : summary.to_s
    end

    def ask_for_summary(chief, request)
      chief.run(request, mcp: :none, tools: :none)
    rescue RobotLab::InferenceError => e
      answer = RobotGuard.completed_result(e, chief)
      raise unless answer

      GuardMonitor.withdraw(e)
      answer
    end

    def inject_summary(content, new_robot)
      recipients(new_robot).each do |robot|
        robot.run("Context from previous conversation: #{content}", mcp: :none, tools: :none)
      end
    end

    # True when +robot+ has a token or cost budget with nothing left.
    def exhausted?(robot)
      ledger = robot.respond_to?(:budget_ledger) ? robot.budget_ledger : nil
      return false unless ledger

      ledger.limits.each_key.any? { ledger.remaining(it) <= 0 }
    end

    # Put +turns+ (user/assistant text) straight into every new robot's
    # conversation, after its own system prompt, and say so in one line.
    # The fallback when a replay or summary cannot run.
    #
    # @param turns [Array<RubyLLM::Message>, nil]
    # @param new_robot [RobotLab::Robot, RobotLab::Network]
    # @param reason [String] why the turns are carried over as text
    def carry_over(turns, new_robot, reason)
      turns = Array(turns)
      return if turns.empty?

      carried = recipients(new_robot).filter_map { carry_turns(it, turns) }.first
      NarrationOutput.note("Note: #{reason}; #{carried_note(carried || Carried.new(turns: turns, unanswered: nil))}")
    end

    # What a carry-over did, for the one-line notes: the turns carried and
    # the trailing question left out because it had no answer (or nil).
    Carried = Data.define(:turns, :unanswered)

    # The longest part of an unanswered question a note quotes.
    QUOTE_LENGTH = 80

    # "carried the N earlier messages over as alternating text turns.",
    # plus the question that was left out, if one was.
    #
    # @param carried [Carried]
    # @return [String]
    def carried_note(carried)
      note = "carried the #{carried.turns.size} earlier messages over as alternating text turns."
      question = carried.unanswered
      question ? "#{note} #{unanswered_note(question)}" : note
    end

    # The sentence naming a question left out of a carry-over, trimmed to
    # one line.
    #
    # @param question [String]
    # @return [String]
    def unanswered_note(question)
      text = question.to_s.split.join(' ')
      text = "#{text[0, QUOTE_LENGTH - 3]}..." if text.length > QUOTE_LENGTH
      "The last question had no answer and was not carried over: \"#{text}\"; ask it again if you still need it."
    end

    # Replace +robot+'s conversation with its system prompt plus +turns+
    # (without the learnings block; see LearningsBlock), made to alternate
    # user/assistant (see #alternating).
    #
    # @return [Carried, nil] what was carried; nil when +robot+ cannot take turns
    def carry_turns(robot, turns)
      return unless robot.respond_to?(:replace_messages)

      system  = Array(robot.messages).select { it.role == :system }
      carried = alternate(turns.map { { role: it.role, content: LearningsBlock.strip(it.content.to_s) } })
      robot.replace_messages(system + carried.turns)
      carried
    end

    # +turns+ ({role:, content:} Hashes, text only) as a conversation that
    # starts with a user message, alternates, and ends with an answer, as
    # providers require. Leaving out tool traffic can break that: a question
    # answered only by tool calls is followed by the next question (the
    # earlier, unanswered one is dropped), text the model wrote before its
    # tool calls is followed by its final answer (the two are joined), and an
    # answer with no question before it is dropped.
    #
    # @param turns [Array<Hash>]
    # @return [Array<Hash>]
    def alternating(turns)
      alternate(turns).turns
    end

    # #alternating, and the trailing question it left out (nil when none).
    #
    # @param turns [Array<Hash>]
    # @return [Carried]
    def alternate(turns)
      carried = turns.each_with_object([]) { |turn, out| add_turn(out, turn) }
      last    = carried.last
      return Carried.new(turns: carried, unanswered: nil) unless last&.fetch(:role) == :user

      Carried.new(turns: carried[0...-1], unanswered: last[:content])
    end

    # Add +turn+ to the alternating list +out+.
    def add_turn(out, turn)
      last = out.last
      role = turn[:role]
      return out << turn if last.nil? ? role == :user : last[:role] != role
      return if last.nil?

      out[-1] = role == :user ? turn : last.merge(content: "#{last[:content]}\n\n#{turn[:content]}")
    end

    # "role: content" lines, one per message, without the learnings block
    # robot_lab put in front of each user message (see LearningsBlock).
    #
    # @param turns [Array<#role, #content>]
    # @return [String]
    def transcript(turns)
      turns.map { "#{it.role}: #{LearningsBlock.strip(it.content.to_s)}" }.join("\n")
    end

    # The prompt asking a model for a continuation summary of +transcript+.
    #
    # @param transcript [String] see #transcript
    # @param focus [Array<String>, String, nil] words to give extra attention to
    # @return [String]
    def summary_prompt(transcript, focus = nil)
      words = Array(focus).join(' ').strip
      emphasis = words.empty? ? '' : "Give extra attention to anything about: #{words}\n\n"
      "#{SUMMARY_INSTRUCTIONS}\n#{emphasis}Conversation:\n#{transcript}"
    end
  end
end
