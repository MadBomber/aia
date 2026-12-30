# frozen_string_literal: true

# lib/aia/durable_memory.rb
#
# memory.durable: true (--durable-memory, AIA_MEMORY__DURABLE) turns on
# robot_lab-durable: long-term memory in PostgreSQL (pgvector) through the
# htm gem. The robots that take part in the conversation -- the chief, the
# robots of a multi-model roster, and recruits -- get the gem's two tools,
# RecallKnowledge and RecordKnowledge, and its hook (Durable::Hook, on each
# robot that has the tools, not on robot_lab's global registry), which opens
# an HTM connection for every run of that robot. Throwaway robots (probes,
# verifiers, the foreman, /spawn specialists, the /compact summarizer) get
# neither.
#
# The gem runs alongside the learnings file store (learnings.enabled); it
# does not replace it. robot_lab-durable has no way to list everything it
# holds or to remove one entry, and aia's learnings store must do both
# (/learnings, /forget), so it cannot back AIA::Learnings.store_builder.
# What a robot records with RecordKnowledge, and a learning a robot makes
# during one of its runs, go to HTM; /learn and /forget keep using the file.
#
# robot_lab-durable 0.6.1's RecordKnowledge calls its own robot's #learn, so
# aia gives each robot its own instance and binds it to that robot.
#
# When the gem or its database is unavailable at startup, aia warns once
# and continues without activating durable memory.

require_relative 'extensions'
require_relative 'extension_settings'
require_relative 'hook_installer'

module AIA
  module DurableMemory
    OUTCOME = 'Continuing without durable memory.'

    # The gem's hook and its two tool classes.
    Api = Data.define(:hook, :recall_tool, :record_tool) do
      def tool_classes = [recall_tool, record_tool]
    end

    class << self
      # @return [#call] () -> the Api, read once the gem is loaded
      attr_accessor :api_reader

      # Off, reading the real gem's classes.
      def reset!
        @api        = nil
        @api_reader = method(:gem_api)
        @unavailable_tools = []
      end

      # The loaded gem's classes.
      #
      # @return [Api]
      def gem_api
        Api.new(hook: RobotLab::Durable::Hook, recall_tool: RobotLab::RecallKnowledge, record_tool: RobotLab::RecordKnowledge)
      end

      # Turn durable memory on when memory.durable is true and HTM is ready.
      #
      # @param config [AIA::Config]
      # @return [Api, nil] the gem's hook and tools, or nil when it is off
      def start(config)
        return nil unless ExtensionSettings.durable?(config)
        return @api if active?

        api = load_api
        return nil unless api

        Extensions.activate(:durable)
        @api = api
      end

      def active?
        !@api.nil?
      end

      # The gem remains loaded even when its backend check failed.
      def unavailable_tool?(tool_class)
        @unavailable_tools.include?(tool_class)
      end

      # New instances of the gem's tools, for one robot ([] when off).
      #
      # @return [Array<RobotLab::Tool>]
      def tools
        active? ? @api.tool_classes.map(&:new) : []
      end

      # Whether +tool+ is one of the gem's tool classes (false when off).
      def tool_class?(tool)
        active? && @api.tool_classes.include?(tool)
      end

      # +tools+ with the gem's tools replaced by new instances, for a robot
      # built from another robot's tools (a recruit gets the chief's).
      #
      # @param tools [Array]
      # @return [Array]
      def fresh(tools)
        return tools unless active?

        tools.reject { |tool| durable_tool?(tool) } + self.tools
      end

      # Register the hook on +robot+ (once) and bind its tools to it, when
      # it was built with the gem's tools (a consensus synthesizer, or a
      # robot whose provider runs its own tools, was not).
      #
      # @param robot [RobotLab::Robot]
      # @return [RobotLab::Robot] robot
      def attach(robot)
        tools = active? ? Array(robot.local_tools).select { durable_tool?(it) } : []
        return robot if tools.empty?

        HookInstaller.register(@api.hook, robot.hooks)
        tools.each { it.robot ||= robot }
        robot
      end

      private

      def load_api
        return nil unless Extensions.require!(:durable, setting: 'memory.durable', outcome: OUTCOME)

        api = api_reader.call
        check_backend!
        @unavailable_tools = []
        api
      rescue StandardError => error
        @unavailable_tools = api.tool_classes if api
        reason = error.message.lines.first.to_s.strip
        Extensions.notifier.call("memory.durable could not start (#{reason}). #{OUTCOME}")
        nil
      end

      def check_backend!
        # HTM.new registers a robot. Read its table without creating a record.
        HTM.db[:robots].select(:id).first
      end

      def durable_tool?(tool)
        @api.tool_classes.any? { tool.is_a?(it) }
      end
    end

    reset!
  end
end
