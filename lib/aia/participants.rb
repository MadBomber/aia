# frozen_string_literal: true

# lib/aia/participants.rb
#
# What the extension gems add to the robots that take part in the
# conversation: the chief, the robots of a multi-model roster, and recruits.
# Throwaway robots (probes, verifiers, the foreman, /spawn specialists, the
# /compact summarizer) are built elsewhere and get none of it.
#
#   .build_options -- RobotLab.build options: durable memory's tools added
#                     to local_tools
#   .attach        -- after the build: durable memory's hook on each robot
#
# With no extension turned on both change nothing.

require_relative 'durable_memory'
require_relative 'history_transfer'

module AIA
  module Participants
    module_function

    # The build options for a participating robot that would get +tools+.
    #
    # @param tools [Array] the local tools it gets without extensions
    # @return [Hash] local_tools:
    def build_options(tools)
      { local_tools: tools + DurableMemory.tools }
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
