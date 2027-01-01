# frozen_string_literal: true

# lib/aia/verification_network.rb
#
# Self-review via consensus: two robots independently answer,
# then a reconciler compares and produces a verified answer.
#
# With two or more models configured, the verifiers use different models
# (and a third model, when given, reconciles). An optional temperature delta
# moves verifier-a below and verifier-b above the configured temperature so
# the two answers genuinely diverge.
#
# Built with a VerificationGate (see .gate), the network runs the gate
# after the verifiers and the reconciler only when the gate activates it:
# when the two answers already agree, no reconciliation is requested.

require_relative 'verification_gate'
require_relative 'participants'

module AIA
  class VerificationNetwork
    TEMPERATURE_RANGE = (0.0..1.0)

    VERIFIER_A_PROMPT = "Answer the following question. Be thorough and precise."
    VERIFIER_B_PROMPT = "Answer the following question independently. " \
                        "Focus on correctness and completeness."
    RECONCILER_PROMPT = "Compare two independent answers to the same question. " \
                        "Identify agreements and disagreements. " \
                        "Produce a final, reconciled answer that is most accurate. " \
                        "Note any areas of uncertainty."

    # The verifier robots' names, which key their results in the network context
    ANSWERS   = %i[verifier-a verifier-b].freeze
    RECONCILE = :reconcile

    class << self
      # A gate for a network built by .build: it compares the two verifiers'
      # answers and activates the reconcile task when they differ.
      #
      # @return [VerificationGate]
      def gate
        VerificationGate.new(answers: ANSWERS, branch: RECONCILE)
      end

      # Build a verification network for the given config.
      #
      # @param config the AIA configuration
      # @param temperature_delta [Numeric, nil] subtracted from the configured
      #   temperature for verifier-a and added for verifier-b (clamped to 0.0..1.0);
      #   nil keeps the configured temperature for both
      # @param gate [VerificationGate, nil] see .gate; nil always reconciles
      # @return [RobotLab::Network] a consensus network with verifiers + reconciler
      # :reek:TooManyStatements -- builds three robots, each with its own model and run config
      def build(config, temperature_delta: nil, gate: nil)
        model_a, model_b, reconciler_model = assign_models(config.models)
        run_config = RobotFactory.build_run_config(config, reconciler_model)
        config_a = verifier_run_config(RobotFactory.build_run_config(config, model_a), temperature_delta, -1)
        config_b = verifier_run_config(RobotFactory.build_run_config(config, model_b), temperature_delta, 1)
        shared = { local_tools: ToolLoader.filtered_tools(config), mcp: RobotFactory.mcp_servers(config) }

        # The block runs with the network as self, so name this class explicitly.
        RobotLab.create_network(name: "aia-verification") do
          extend Participants::Roster
          helper_task RECONCILE
          helper_task :gate if gate

          worker_a = VerificationNetwork.verifier_robot(model_a, "verifier-a", VERIFIER_A_PROMPT, config_a, shared)
          task :verify_a, worker_a, depends_on: :none

          worker_b = VerificationNetwork.verifier_robot(model_b, "verifier-b", VERIFIER_B_PROMPT, config_b, shared)
          task :verify_b, worker_b, depends_on: :none

          reconciler = RobotFactory.build_robot(
            reconciler_model,
            name:          "reconciler",
            system_prompt: RECONCILER_PROMPT,
            config:        run_config
          )
          if gate
            task :gate, gate, depends_on: %i[verify_a verify_b]
            task RECONCILE, reconciler, depends_on: :optional
          else
            task RECONCILE, reconciler, depends_on: %i[verify_a verify_b]
          end
        end
      end

      # One verifier robot. +shared+ holds the tools and MCP servers
      # (local_tools:, mcp:) that both verifiers use.
      def verifier_robot(model, name, prompt, run_config, shared)
        RobotFactory.build_robot(model, name: name, system_prompt: prompt, config: run_config, **shared)
      end

      # Models for verifier-a, verifier-b and the reconciler.
      #
      #   1 model  -> [m0, m0, m0]
      #   2 models -> [m0, m1, m0]
      #   3+       -> [m0, m1, m2]
      def assign_models(models)
        first = models.first
        [first, models[1] || first, models[2] || first]
      end

      # Run config for one verifier, built for that verifier's own model.
      # +direction+ is -1 (verifier-a) or 1 (verifier-b). The delta is only
      # applied when the run config sets a temperature (models that reject
      # temperature get none).
      def verifier_run_config(run_config, delta, direction)
        base = run_config.to_h[:temperature]
        return run_config unless delta && base

        run_config.merge(temperature: clamp_temperature(base + (direction * delta)))
      end

      def clamp_temperature(value)
        value.to_f.clamp(TEMPERATURE_RANGE.min, TEMPERATURE_RANGE.max).round(4)
      end
    end
  end
end
