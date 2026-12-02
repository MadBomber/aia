# frozen_string_literal: true

# lib/aia/compaction_summarizer.rb
#
# The model /compact asks for summaries. It is a short-lived robot of its own
# (like the /decompose and /orchestrate probes), so the summary requests and
# replies never land in the conversation being compacted. It runs the
# session's primary model with no tools and no MCP servers, and with the same
# robot: guards as every other robot aia builds, so robot.token_budget and
# robot.cost_budget cap what one /compact may spend. Its own history is
# cleared before every request: each summary starts from a blank slate.

module AIA
  class CompactionSummarizer
    NAME = 'aia-summarizer'

    # A summarizer for the primary model in +config+, or nil when one can't
    # be built (no model configured, or the build failed).
    #
    # @param config [AIA::Config, nil]
    # @return [CompactionSummarizer, nil]
    def self.build(config = AIA.config)
      spec = config.respond_to?(:models) ? Array(config.models).first : nil
      return nil unless spec

      new(RobotFactory.build_robot(spec, name: NAME, system_prompt: nil,
                                         config: RobotFactory.build_run_config(config, spec)))
    rescue StandardError => e
      LoggerManager.aia_logger.warn("/compact summarizer unavailable: #{e.class}: #{e.message}")
      nil
    end

    # @param robot [RobotLab::Robot] a robot reserved for summarizing
    def initialize(robot)
      @robot = robot
    end

    # Send +prompt+ and return the reply text.
    #
    # @param prompt [String]
    # @return [String]
    # @raise [AIA::Error] when the reply is empty; whatever Robot#run raises
    def call(prompt)
      robot = @robot
      robot.clear_messages(keep_system: false)
      result = robot.run(prompt, mcp: :none, tools: :none)
      text   = (result.respond_to?(:reply) ? result.reply : result).to_s.strip
      raise Error, 'the summarizer returned an empty reply' if text.empty?

      text
    end
  end
end
