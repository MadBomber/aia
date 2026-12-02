# frozen_string_literal: true

# lib/aia/context_compactor.rb
#
# The work behind /compact. Two strategies, applied to every robot in the
# session:
#
#   relevance (default)  robot_lab's HistoryCompressor, the algorithm behind
#                        Robot#compress_history: earlier turns that score
#                        low against the recent ones are dropped, middling
#                        ones are condensed by the summarizer, the last three
#                        exchanges and all tool traffic are kept.
#   summary (--summary)  the whole conversation becomes one summary message;
#                        system prompts are kept.
#
# Every robot's new history is worked out before any robot is changed, so a
# summarizer that fails leaves the whole session as it was. When something
# will change, the checkpoint callable runs first (ContextDirectives saves
# the pre-compact checkpoint), then the new histories are applied.

module AIA
  class ContextCompactor
    SUMMARY_FLAG = '--summary'

    # The checkpoint saved before compacting; /restore pre-compact undoes it.
    CHECKPOINT = 'pre-compact'

    # Robot#compress_history's defaults.
    COMPRESS_OPTIONS = { recent_turns: 3, keep_threshold: 0.6, drop_threshold: 0.2 }.freeze

    # --summary leaves a conversation of fewer user/assistant messages alone:
    # one exchange is no longer than its summary.
    MIN_SUMMARY_MESSAGES = 3

    SUMMARY_HEADER = 'Summary of the conversation so far:'

    # The reply that completes the summary exchange, so the history ends on
    # an answer and the next prompt does not follow another user message.
    SUMMARY_ACK = 'Understood. I will continue from this summary.'

    # replace_messages failed part way and putting the robots back failed too.
    class PartlyApplied < Error; end

    # One robot's history before and after compaction.
    Change = Data.define(:name, :before, :after) do
      # True when a message was removed, added or replaced.
      def changed?
        after.map(&:object_id) != before.map(&:object_id)
      end

      # "Tobor: 24 → 11 messages, ~8,300 → ~2,950 tokens"
      def to_s
        return "#{name}: unchanged" unless changed?

        "#{name}: #{ContextUsage.shrinkage(before, after)}"
      end
    end

    # @param robots [Hash{String => RobotLab::Robot}] every robot in the session
    # @param summarizer [#call, nil] prompt → reply text (CompactionSummarizer)
    # @param checkpoint [#call] saves the conversation before it is changed
    def initialize(robots:, summarizer:, checkpoint:)
      @robots     = robots
      @summarizer = summarizer
      @checkpoint = checkpoint
    end

    # Run /compact with its arguments and describe the outcome.
    #
    # @param args [Array<String>] "--summary" and/or focus words
    # @return [String] the report shown to the user
    def call(args)
      summary = args.include?(SUMMARY_FLAG)
      focus   = args - [SUMMARY_FLAG]
      return 'Error: /compact --summary needs a model to write the summary, and none could be set up.' if summary && !@summarizer

      changes = plan(summary, focus)
      return nothing_to_compact(summary) if changes.none?(&:changed?)

      @checkpoint.call
      apply(changes)
      report(summary, changes)
    rescue StandardError => e
      failure(e, summary)
    end

    # The one-line report for an error that ended /compact.
    #
    # @param error [StandardError]
    # @param summary [Boolean] whether this was /compact --summary
    # @return [String]
    def failure(error, summary)
      case error
      when CompactionSummarizer::Stopped then stopped(error, summary)
      when PartlyApplied
        "Compaction failed part way (#{error.message}), and putting the conversations back failed too; " \
        "/restore #{CHECKPOINT} brings them back."
      else "Compaction failed, conversation unchanged: #{RobotGuard.describe(error)}"
      end
    end

    # The new history of every robot; nothing is changed yet.
    #
    # @return [Array<Change>]
    def plan(summary, focus)
      @robots.map do |name, robot|
        before = robot.messages.dup
        after  = summary ? summarized(robot, before, focus) : compressed(before, focus)
        Change.new(name: name, before: before, after: after)
      end
    end

    # Relevance compression of +messages+, condensing middling turns when a
    # summarizer is available and dropping them otherwise.
    #
    # A retained tool round keeps the user message that opened it (see
    # ToolRoundOpeners).
    #
    # @return [Array] the compressed messages (+messages+ itself when unchanged)
    def compressed(messages, focus)
      result = RobotLab::HistoryCompressor.new(messages: messages, summarizer: condenser(focus), **COMPRESS_OPTIONS).call
      result.equal?(messages) ? result : ToolRoundOpeners.restore(messages, result)
    end

    # The system prompt(s) of +messages+ followed by one summary message and
    # a short acknowledgement, the shape /model's summary hand-over leaves.
    #
    # @return [Array] +messages+ itself when the conversation is too short
    def summarized(robot, messages, focus)
      turns = HistoryTransfer.conversation(robot)
      return messages if turns.size < MIN_SUMMARY_MESSAGES

      text = @summarizer.call(HistoryTransfer.summary_prompt(HistoryTransfer.transcript(turns), focus))
      messages.select { it.role == :system } +
        [RubyLLM::Message.new(role: :user, content: "#{SUMMARY_HEADER}\n\n#{text}"),
         RubyLLM::Message.new(role: :assistant, content: SUMMARY_ACK)]
    end

    # The callable HistoryCompressor uses on a middling turn, or nil (drop it)
    # without a summarizer. An empty reply drops that one message, as
    # HistoryCompressor does with an empty summary, instead of failing.
    #
    # @return [Proc, nil]
    def condenser(focus)
      return nil unless @summarizer

      ->(text) { condense(text, focus) }
    end

    # @return [String] the condensed text, or '' to drop the message
    def condense(text, focus)
      @summarizer.call(condense_prompt(text, focus))
    rescue CompactionSummarizer::EmptyReply
      ''
    end

    # The prompt for condensing one earlier message.
    #
    # @param text [String] the message
    # @param focus [Array<String>] words to keep in view
    # @return [String]
    def condense_prompt(text, focus)
      words = focus.join(' ').strip
      emphasis = words.empty? ? '' : " Keep anything about: #{words}."
      'Condense this message from earlier in a conversation to one or two sentences. Keep facts, decisions, ' \
        "file paths and identifiers exactly as written.#{emphasis} Reply with the condensed text only.\n\n" \
        "Message:\n#{text}"
    end

    # The one-line report when a robot guard stopped the summarizer.
    #
    # @param error [CompactionSummarizer::Stopped]
    # @param summary [Boolean] whether this was /compact --summary
    # @return [String]
    def stopped(error, summary)
      alternative = summary ? '' : ', or use /compact --summary (one request per robot instead of one per condensed message)'
      "Compaction stopped, conversation unchanged: the summarizer hit its limit (#{error.message}). " \
        "Raise #{error.setting} with /config#{alternative}."
    end

    # Give each changed robot its new history. If that fails part way, the
    # robots already touched get their old history back, so "unchanged" in
    # the failure report stays true; PartlyApplied when that fails too.
    def apply(changes)
      touched = []
      changes.select(&:changed?).each do |change|
        touched << change
        @robots[change.name].replace_messages(change.after)
      end
    rescue StandardError
      roll_back(touched)
      raise
    end

    def roll_back(touched)
      touched.each { @robots[it.name].replace_messages(it.before) }
    rescue StandardError => e
      raise PartlyApplied, e.message
    end

    # One line when the last summary request crossed the summarizer's budget:
    # that reply was used, and a further request in this /compact would have
    # been refused.
    def overrun_note
      overrun = @summarizer.respond_to?(:overrun) ? @summarizer.overrun : nil
      "The summarizer's budget is now spent (#{overrun}); its last reply was still used." if overrun
    end

    def nothing_to_compact(summary)
      reason = summary ? 'too short to summarize' : 'short, or all of it is still relevant'
      "Nothing to compact: the conversation is #{reason}."
    end

    def report(summary, changes)
      lines = [summary ? 'Replaced the conversation with a summary.' : 'Compacted the conversation by relevance.']
      lines << 'No model was available to summarize, so less relevant turns were dropped.' unless summary || @summarizer
      lines.concat(changes.map { "  #{it}" })
      lines << overrun_note if overrun_note
      lines << "/restore #{CHECKPOINT} undoes this."
      lines.join("\n")
    end
  end
end
