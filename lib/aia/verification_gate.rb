# frozen_string_literal: true

# lib/aia/verification_gate.rb
#
# /verify asks two robots for independent answers and a third to reconcile
# them. When the two answers already say the same thing, the reconciler has
# nothing to do, so the gate, a network step between the verifiers and the
# reconciler, leaves the reconciler (an optional task) dormant and the
# request is never made. Otherwise it activates the reconciler, as before.
#
# "The same thing" is judged conservatively, because skipping a needed
# reconciliation would hide a disagreement /verify exists to catch:
#
#   - RobotLab::Convergence.similarity (stemmed term-frequency cosine) is at
#     least THRESHOLD. Core's default of 0.85 also passes paraphrases and
#     answers that share a topic but not a conclusion, so aia asks for more.
#   - Every word and number in one answer appears in the other. A lexical
#     score barely moves when a long answer changes one name or figure
#     ("Canberra" / "Sydney", "42" / "43"); this catches those.
#
# Both answers must also be real replies: a robot whose error robot_lab
# turned into an "Error: ..." reply has no raw response. When the scorer
# is unavailable (no classifier gem) or anything else goes wrong, the
# reconciler runs: today's behaviour.

module AIA
  class VerificationGate
    THRESHOLD = 0.95

    # +score+ is nil when the answers were not compared.
    Outcome = Data.define(:agreed, :score) do
      def self.compared(score, agreed) = new(agreed: agreed, score: score)
      def self.not_compared = new(agreed: false, score: nil)
    end

    attr_reader :name, :outcome

    # @param answers [Array<Symbol>] the two verifier robots' names, which
    #   key their results in the network's context
    # @param branch [Symbol] the optional task to activate when they differ
    # @param threshold [Float]
    # @param scorer [#similarity] RobotLab::Convergence
    # :reek:LongParameterList -- each keyword is an independent, defaulted collaborator or setting
    def initialize(answers:, branch:, name: 'verification-gate', threshold: THRESHOLD, scorer: RobotLab::Convergence)
      @answers   = answers
      @branch    = branch
      @name      = name
      @threshold = threshold
      @scorer    = scorer
      @outcome   = nil
    end

    # SimpleFlow step: compare the answers, activate the branch unless they
    # agree. Never raises: a failure activates the branch.
    #
    # @param result [SimpleFlow::Result]
    # @return [SimpleFlow::Result]
    def call(result)
      first, second = result.context.values_at(*@answers)
      @outcome = self.class.compare(first, second, threshold: @threshold, scorer: @scorer)
      @outcome.agreed ? result : result.activate(@branch)
    rescue StandardError => e
      LoggerManager.aia_logger.warn("/verify convergence check failed: #{e.class}: #{e.message}")
      @outcome = Outcome.not_compared
      result.activate(@branch)
    end

    class << self
      # Whether two verifier results agree, and their similarity.
      #
      # @param first [RobotLab::RobotResult, nil]
      # @param second [RobotLab::RobotResult, nil]
      # @param threshold [Float]
      # @param scorer [#similarity]
      # @return [Outcome]
      def compare(first, second, threshold: THRESHOLD, scorer: RobotLab::Convergence)
        text_a = answer_text(first)
        text_b = answer_text(second)
        return Outcome.not_compared unless text_a && text_b

        # The scorer returns 0.0 for texts shorter than MIN_TEXT_LENGTH, so
        # short answers are compared as normalized text instead.
        if [text_a, text_b].map(&:length).min < RobotLab::Convergence::MIN_TEXT_LENGTH
          same = normalize(text_a) == normalize(text_b)
          return Outcome.compared(same ? 1.0 : 0.0, same)
        end

        score = scorer.similarity(text_a, text_b)
        Outcome.compared(score, score >= threshold && same_words?(text_a, text_b))
      rescue StandardError => e
        LoggerManager.aia_logger.warn("/verify convergence check unavailable: #{e.class}: #{e.message}")
        Outcome.not_compared
      end

      # The reply text of a result that holds a real LLM answer, or nil.
      #
      # @param result [Object]
      # @return [String, nil]
      def answer_text(result)
        return nil unless result.respond_to?(:raw) && result.raw && result.respond_to?(:reply)

        text = result.reply.to_s.strip
        text.empty? ? nil : text
      end

      # Downcased text with runs of whitespace collapsed.
      def normalize(text)
        text.downcase.split.join(' ')
      end

      # True when each text uses only words (and numbers) the other uses.
      def same_words?(text_a, text_b)
        words(text_a) == words(text_b)
      end

      # @return [Set<String>]
      def words(text)
        text.downcase.scan(/[[:alnum:]]+(?:[.,'][[:alnum:]]+)*/).to_set
      end
    end
  end
end
