# frozen_string_literal: true

# lib/aia/network_builder.rb
#
# Stateless module for building RobotLab::Network instances.
# Extracted from RobotFactory to reduce its size and isolate
# the network-specific construction logic.

require_relative 'fan_in'

module AIA
  module NetworkBuilder
    module_function

    # Build a network where each prompt in the pipeline is a sequential step.
    #
    # @param config [AIA::Config]
    # @param namer [RobotNamer]
    # @return [RobotLab::Network]
    # :reek:TooManyStatements -- gathers shared robot inputs then declares one network task per pipeline step
    def build_pipeline_network(config, namer)
      prompts = config.pipeline
      run_config = RobotFactory.build_run_config(config)
      tools = ToolLoader.filtered_tools(config)
      mcp = RobotFactory.mcp_servers(config)
      model_spec = config.models.first

      RobotLab.create_network(name: "aia-pipeline") do
        prev = nil
        prompts.each_with_index do |_prompt_id, i|
          task_name = :"step_#{i}"
          robot = RobotFactory.build_robot(
            model_spec,
            name:          "#{namer.name_for(model_spec.name)}-s#{i}",
            system_prompt: nil,
            local_tools:   tools,
            mcp:           mcp,
            config:        run_config
          )
          task task_name, robot, depends_on: prev ? [prev] : :none
          prev = task_name
        end
      end
    end

    # Build a network where multiple models run in parallel.
    #
    # @param config [AIA::Config]
    # @param namer [RobotNamer]
    # @return [RobotLab::Network]
    def build_parallel_network(config, namer)
      tools = ToolLoader.filtered_tools(config)
      mcp = RobotFactory.mcp_servers(config)
      aia_config = config
      roster = config.models.map { |spec| { name: namer.name_for(spec.name), spec: spec } }
      build_robot = ->(entry) { build_roster_robot(entry, roster, tools, mcp, aia_config) }

      RobotLab.create_network(name: "aia-parallel") do
        roster.each do |entry|
          task entry[:spec].internal_id.to_sym, build_robot.call(entry), depends_on: :none
        end
      end
    end

    # Build a consensus network: all models run in parallel, then a
    # synthesizer merges the results.
    #
    # @param config [AIA::Config]
    # @param namer [RobotNamer]
    # @return [RobotLab::Network]
    # :reek:TooManyStatements -- gathers shared robot inputs, declares one task per roster member plus the synthesizer
    def build_consensus_network(config, namer)
      run_config = RobotFactory.build_run_config(config)
      tools  = ToolLoader.filtered_tools(config)
      mcp    = RobotFactory.mcp_servers(config)
      models = config.models
      primary = models.first
      aia_config = config
      roster = models.map { |spec| { name: namer.name_for(spec.name), spec: spec } }
      build_robot = ->(entry) { build_roster_robot(entry, roster, tools, mcp, aia_config) }

      RobotLab.create_network(name: "aia-consensus") do
        roster.each do |entry|
          task entry[:spec].internal_id.to_sym, build_robot.call(entry), depends_on: :none
        end

        synthesizer = RobotFactory.build_robot(
          primary,
          name:          "Weaver",
          system_prompt: "You are a synthesizer. Review the responses from multiple AI models " \
                         "and create a unified, coherent response that captures the best " \
                         "insights from each.",
          config:        run_config
        )
        task :consensus, FanIn.new(synthesizer, sources: roster.map { |entry| entry[:name] }),
             depends_on: models.map { |s| s.internal_id.to_sym }
      end
    end

    # Shared helper: builds a single roster robot (used by parallel and consensus networks).
    # Each robot gets a run config built for its own model, so a parameter one
    # model rejects (e.g. temperature) is left out only for that model.
    # :reek:LongParameterList { max_params: 5 } -- pass-through of the shared per-network build inputs
    def build_roster_robot(entry, roster, tools, mcp, aia_config)
      spec = entry[:spec]
      identity = SystemPromptAssembler.build_identity_prompt(entry[:name], spec, roster)
      base_prompt = SystemPromptAssembler.resolve_system_prompt(aia_config, spec)
      system_prompt = [identity, base_prompt].compact.join("\n\n")
      RobotFactory.build_robot(
        spec,
        name:          entry[:name],
        system_prompt: system_prompt,
        **Participants.build_options(tools),
        mcp:           mcp,
        config:        RobotFactory.build_run_config(aia_config, spec)
      )
    end

    # Build a concurrent MCP network where independent server groups
    # run in parallel with a synthesizer to merge results.
    #
    # @param config [AIA::Config]
    # @param namer [RobotNamer]
    # @param server_groups [Array<Array<Hash>>]
    # @return [RobotLab::Network]
    # :reek:TooManyStatements -- gathers shared robot inputs, declares one task per server group plus the synthesizer
    def build_concurrent_mcp_network(config, namer, server_groups)
      run_config = RobotFactory.build_run_config(config)
      tools = ToolLoader.filtered_tools(config)
      model_spec = config.models.first
      system_prompt = SystemPromptAssembler.resolve_system_prompt(config, model_spec)
      group_servers = server_groups.map { RobotFactory.mcp_servers(config, it) }
      worker_names = group_servers.each_index.map { |i| "#{namer.name_for(model_spec.name)}-w#{i}" }

      network = RobotLab.create_network(name: "aia-concurrent-mcp") do
        group_servers.each_with_index do |servers, i|
          robot = RobotFactory.build_robot(
            model_spec,
            name:          worker_names[i],
            system_prompt: system_prompt,
            local_tools:   tools,
            mcp:           servers,
            config:        run_config
          )
          task :"mcp_worker_#{i}", robot, depends_on: :none
        end

        synthesizer = RobotFactory.build_robot(
          model_spec,
          name:          "Weaver",
          system_prompt: "You are a synthesizer. Merge the following results from " \
                         "multiple specialized queries into a coherent response. " \
                         "Preserve all relevant information. Resolve contradictions.",
          config:        run_config
        )
        task :synthesize, FanIn.new(synthesizer, sources: worker_names),
             depends_on: server_groups.each_index.map { |i| :"mcp_worker_#{i}" }
      end

      RobotFactory.initialize_network_memory(network, config)
      RobotFactory.setup_memory_subscriptions(network, config)
      network
    end
  end
end
