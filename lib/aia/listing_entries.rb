# frozen_string_literal: true

# lib/aia/listing_entries.rb
#
# The data behind --mcp-list and --list-tools. Both the human renderers in
# ConfigValidator and the --json output (AIA::JsonListing) consume these
# plain Hashes, so what is gathered is the same in both forms.

require_relative 'tool_introspection'

module AIA
  module ListingEntries
    module_function

    # The --mcp-list data. Env values are left out: they often hold secrets.
    #
    # @param servers [Array<Hash, Class, String>] the selected server entries
    # @param filter_active [Boolean] whether --mcp-use/--mcp-skip narrowed them
    # @return [Hash] { filter_active:, servers: [...] }
    def mcp_servers(servers, filter_active:)
      { filter_active: filter_active, servers: servers.map { mcp_server(McpServerConfig.from_hash(it)) } }
    end

    # One server: how it is reached, without its environment.
    def mcp_server(server_config)
      url = server_config.url
      http = server_config.command.nil? && !url.nil?
      { name: server_config.name, transport: http ? 'http' : 'stdio',
        command: server_config.command, args: server_config.args, url: url }
    end

    # The --list-tools data: local tools first, then each connected MCP
    # server's tools, plus one status entry per MCP server tried.
    #
    # @param local_tools [Array] tool classes or instances
    # @param server_results [Array<Hash>] { name:, tools: } or { name:, error: }
    # @return [Hash] { tools: [...], mcp_servers: [...] }
    def tools(local_tools, server_results)
      local = local_tools.map { tool(it, source: 'local') }
      remote = server_results.flat_map do |result|
        Array(result[:tools]).map { tool(it, source: 'mcp', server: result[:name]) }
      end
      { tools: local + remote, mcp_servers: server_results.map { server_status(it) } }
    end

    # One tool: the name the model calls it by, its description, where it
    # comes from, and its JSON Schema parameters when the tool can say.
    def tool(tool, source:, server: nil)
      { name: ToolIntrospection.tool_name(tool), description: ToolIntrospection.tool_description(tool).strip,
        source: source, server: server, parameters: parameters(tool) }
    end

    # A tool's parameters as JSON Schema, or nil. Tool classes are
    # instantiated the way ToolLoader already does when discovering them.
    def parameters(tool)
      instance = tool.is_a?(Class) ? tool.new : tool
      instance.respond_to?(:parameters_schema) ? instance.parameters_schema : nil
    rescue StandardError, LoadError
      nil
    end

    def server_status(result)
      error = result[:error]
      return { name: result[:name], status: 'error', tool_count: 0, error: error } if error

      { name: result[:name], status: 'connected', tool_count: Array(result[:tools]).size, error: nil }
    end

    # The tools of each connected server, keyed by server name, in the
    # order the servers were tried: the grouping both human renderers show.
    def connected_groups(listing)
      tools = listing[:tools]
      listing[:mcp_servers].select { it[:status] == 'connected' }.to_h do |status|
        name = status[:name]
        [name, tools.select { |entry| entry[:source] == 'mcp' && entry[:server] == name }]
      end
    end

    def local_tools(listing) = listing[:tools].select { it[:source] == 'local' }
  end
end
