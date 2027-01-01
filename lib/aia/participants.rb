# frozen_string_literal: true

# lib/aia/participants.rb
#
# What the extension gems add to the robots that take part in the
# conversation: the chief, the robots of a multi-model roster, and recruits.
# Throwaway robots (probes, verifiers, the foreman, /spawn specialists, the
# /compact summarizer) are built elsewhere and get none of it.
#
#   .build_options -- RobotLab.build options: durable memory's tools added
#                     to local_tools, and skills: in skills.mode auto
#   .attach        -- after the build: durable memory's hook on each robot
#   .configured    -- includes the synthesizer for settings and saved learnings
#
# Crew.recruit spawns recruits from the chief and adds the same itself: fresh
# durable tools (DurableMemory.fresh) and SkillsAuto.build_options less the
# recruit's own skills; a resumed session, /forget and /model recruit
# through it, and rebuild the chief and roster through RobotFactory.build.
#
# With no extension turned on both change nothing.

require_relative 'durable_memory'
require_relative 'skills_auto'
require_relative 'history_transfer'

module AIA
  module Participants
    # Only the networks with helper steps extend this. RobotLab's task
    # registry still drives execution. The live crew includes later recruits,
    # even a recruit with the same display name as a helper.
    module Roster
      def crew
        robots.except(*@helper_tasks).values
      end

      private

      def helper_task(key)
        (@helper_tasks ||= []) << key.to_s
      end
    end

    module_function

    # Stored learnings and settings reach the synthesizer too. Directed
    # messages and history transfer use the smaller conversational crew.
    def configured(runnable)
      runnable.respond_to?(:available_robots) ? runnable.available_robots : HistoryTransfer.recipients(runnable)
    end

    # The build options for a participating robot that would get +tools+.
    #
    # @param tools [Array] the local tools it gets without extensions
    # @return [Hash] local_tools:, plus skills: in skills.mode auto
    def build_options(tools)
      { local_tools: tools + DurableMemory.tools, **SkillsAuto.build_options }
    end

    # Set up each robot of +runnable+ for the extensions after it is built.
    #
    # @param runnable [RobotLab::Robot, RobotLab::Network]
    # @return [RobotLab::Robot, RobotLab::Network] runnable
    def attach(runnable)
      HistoryTransfer.recipients(runnable).each { DurableMemory.attach(it) }
      runnable
    end
  end
end
