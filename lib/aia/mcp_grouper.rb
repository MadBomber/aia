# frozen_string_literal: true

# lib/aia/mcp_grouper.rb
#
# Groups MCP servers into independent sets that can run concurrently.
# Servers with the same `group` value must run sequentially.
# Servers without a group are each independent.

module AIA
  class MCPGrouper
    DEFAULT_CONCURRENCY_THRESHOLD = 2

    # The server groups for a concurrent MCP run, or nil when running
    # concurrently isn't worth it: fewer than two configured servers, at most
    # one selected by discovery (--mcp-use/--mcp-skip), or fewer independent
    # groups than concurrency.threshold. Used by both the chat and pipeline paths.
    #
    # @param config the AIA configuration
    # @return [Array<Array<Hash>>, nil]
    def self.concurrent_groups(config)
      return nil unless (config.mcp_servers || []).size > 1

      relevant = MCPDiscovery.new.discover(config)
      return nil if relevant.size <= 1

      groups = new.group(relevant)
      groups.size < concurrency_threshold(config) ? nil : groups
    end

    # concurrency.threshold from config, or 2 when it isn't set.
    def self.concurrency_threshold(config)
      concurrency = config.respond_to?(:concurrency) ? config.concurrency : nil
      threshold   = concurrency.threshold if concurrency.respond_to?(:threshold)
      threshold || DEFAULT_CONCURRENCY_THRESHOLD
    end

    # Group MCP servers into independent sets.
    #
    # @param servers [Array<Hash>] MCP server configs
    # @return [Array<Array<Hash>>] groups of servers that can run concurrently
    def group(servers)
      return [] if servers.nil? || servers.empty?

      independent = []
      groups = Hash.new { |h, k| h[k] = [] }

      servers.each do |server|
        # Only a Hash config can carry a group; a RubyLLM::MCP class is independent.
        group_name = server.is_a?(Hash) ? (server[:group] || server["group"]) : nil
        if group_name
          groups[group_name] << server
        else
          independent << [server]  # Each independent server is its own group
        end
      end

      independent + groups.values
    end
  end
end
