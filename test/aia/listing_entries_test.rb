# frozen_string_literal: true

require_relative '../test_helper'

class ListingEntriesTest < Minitest::Test
  Tool = Struct.new(:name, :description)

  class SchemaTool
    def name = 'schema'
    def description = "  Has params.  \n"
    def parameters_schema = { type: 'object', properties: { q: { type: 'string' } } }
  end

  class BrokenSchemaTool
    def name = 'broken'
    def description = ''
    def parameters_schema = raise(ArgumentError, 'bad schema')
  end

  def test_mcp_server_entry_for_a_command_server_leaves_out_env
    entry = AIA::ListingEntries.mcp_servers(
      [{ name: 'gh', command: 'gh', args: ['mcp'], env: { 'TOKEN' => 'secret' } }], filter_active: false
    )

    assert_equal({ filter_active: false,
                   servers: [{ name: 'gh', transport: 'stdio', command: 'gh', args: ['mcp'], url: nil }] }, entry)
  end

  def test_mcp_server_entry_for_a_url_server
    entry = AIA::ListingEntries.mcp_servers([{ name: 'remote', url: 'https://x.test/mcp' }], filter_active: true)
    assert_equal [{ name: 'remote', transport: 'http', command: nil, args: [], url: 'https://x.test/mcp' }], entry[:servers]
    assert entry[:filter_active]
  end

  def test_tool_entry
    entry = AIA::ListingEntries.tool(SchemaTool.new, source: 'local')
    assert_equal({ name: 'schema', description: 'Has params.', source: 'local', server: nil,
                   parameters: { type: 'object', properties: { q: { type: 'string' } } } }, entry)
  end

  def test_parameters_is_nil_when_unavailable_or_failing
    assert_nil AIA::ListingEntries.parameters(Tool.new('plain', ''))
    assert_nil AIA::ListingEntries.parameters(BrokenSchemaTool.new)
  end

  def test_parameters_instantiates_tool_classes
    assert_equal 'object', AIA::ListingEntries.parameters(SchemaTool)[:type]
  end

  def test_tools_lists_local_then_mcp_tools_with_server_status
    listing = AIA::ListingEntries.tools(
      [Tool.new('date', 'Today.')],
      [{ name: 'svc', tools: [Tool.new('lookup', 'Find.')] }, { name: 'down', error: 'refused' }]
    )

    assert_equal([%w[date local], %w[lookup mcp]], listing[:tools].map { [it[:name], it[:source]] })
    assert_equal 'svc', listing[:tools].last[:server]
    assert_equal [{ name: 'svc', status: 'connected', tool_count: 1, error: nil },
                  { name: 'down', status: 'error', tool_count: 0, error: 'refused' }], listing[:mcp_servers]
  end

  def test_connected_groups_and_local_tools
    listing = AIA::ListingEntries.tools(
      [Tool.new('date', '')],
      [{ name: 'empty', tools: [] }, { name: 'svc', tools: [Tool.new('lookup', '')] }, { name: 'down', error: 'x' }]
    )

    groups = AIA::ListingEntries.connected_groups(listing)
    assert_equal %w[empty svc], groups.keys
    assert_empty groups['empty']
    assert_equal(['lookup'], groups['svc'].map { it[:name] })
    assert_equal(['date'], AIA::ListingEntries.local_tools(listing).map { it[:name] })
  end
end
