# frozen_string_literal: true

# test/aia/json_listing_commands_test.rb
#
# --json through the live listing handlers in ConfigValidator, and the
# CLIParser checks on where --json may be used.

require_relative '../test_helper'
require 'json'
require 'ostruct'
require 'tmpdir'
require 'fileutils'

class JsonListingCommandsTest < Minitest::Test
  Tool = Struct.new(:name, :description)

  def setup
    @dir = Dir.mktmpdir('aia_json_listing')
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  # Runs a handler and returns [parsed stdout, result].
  def run_json(handler, config)
    result = nil
    out, = capture_io { result = AIA::ConfigValidator.send(handler, config) }
    [JSON.parse(out), result]
  end

  def test_list_skills_json
    FileUtils.mkdir_p(File.join(@dir, 'good'))
    File.write(File.join(@dir, 'good', 'SKILL.md'), "---\nname: good\ndescription: Works.\n---\n")
    FileUtils.mkdir_p(File.join(@dir, 'hollow'))
    config = OpenStruct.new(list_skills: true, json_output: true, skills: OpenStruct.new(dir: @dir))

    doc, result = run_json(:handle_list_skills, config)

    assert_equal :early_exit, result
    assert_equal [1, 'list-skills', true], doc.values_at('schema_version', 'command', 'ok')
    assert_equal true, doc['dir_exists']
    assert_equal({ 'id' => 'good', 'name' => 'good', 'description' => 'Works.', 'path' => File.join(@dir, 'good'),
                   'front_matter' => { 'name' => 'good', 'description' => 'Works.' } }, doc['skills'].first)
    assert_equal [{ 'skill' => 'hollow', 'path' => File.join(@dir, 'hollow'), 'problem' => 'missing_skill_md',
                    'message' => 'no SKILL.md; AIA cannot load this folder as a skill' }], doc['problems']
  end

  def test_list_roles_json
    FileUtils.mkdir_p(File.join(@dir, 'roles'))
    File.write(File.join(@dir, 'roles', 'editor.md'), "---\ndescription: Edits\n---\nYou edit.")
    prompts = OpenStruct.new(dir: @dir, roles_prefix: 'roles', extname: '.md')

    doc, = run_json(:handle_list_roles, OpenStruct.new(list_roles: true, json_output: true, prompts: prompts))

    assert_equal 'list-roles', doc['command']
    assert_equal File.join(@dir, 'roles'), doc['dir']
    assert_equal [{ 'id' => 'editor', 'path' => File.join(@dir, 'roles', 'editor.md'),
                    'front_matter' => { 'description' => 'Edits' } }], doc['roles']
  end

  def test_mcp_list_json_leaves_out_env
    config = OpenStruct.new(
      mcp_list: true, json_output: true, mcp_use: ['gh'], mcp_skip: [],
      mcp_servers: [{ name: 'gh', command: 'gh', args: ['mcp'], env: { 'GH_TOKEN' => 'secret' } }, { name: 'other' }]
    )

    out, = capture_io { AIA::ConfigValidator.send(:handle_mcp_list, config) }
    doc = JSON.parse(out)

    refute_includes out, 'secret'
    assert_equal 'mcp-list', doc['command']
    assert_equal true, doc['filter_active']
    assert_equal [{ 'name' => 'gh', 'transport' => 'stdio', 'command' => 'gh', 'args' => ['mcp'], 'url' => nil }],
                 doc['servers']
  end

  def test_list_tools_json_with_mcp_servers
    AIA::ToolLoader.stubs(:load_tools)
    AIA::ToolLoader.stubs(:filtered_tools).returns([Tool.new('date', 'Today.')])
    server = mock('mcp_server')
    server.stubs(:tools).returns([Tool.new('lookup', 'Find.')])
    server.stubs(:close)
    RobotLab::MCP.stubs(:build).returns(server)
    config = OpenStruct.new(list_tools: true, mcp_list: true, json_output: true, mcp_use: [], mcp_skip: [],
                            mcp_servers: [{ name: 'svc', command: 'svc-bin', args: [] }])

    out, err = capture_io { AIA::ConfigValidator.send(:handle_list_tools, config) }
    doc = JSON.parse(out)

    assert_match(/Connecting to svc/, err) # progress stays on stderr
    assert_equal 'list-tools', doc['command']
    assert_equal([%w[date local], %w[lookup mcp]], doc['tools'].map { it.values_at('name', 'source') })
    assert_equal [{ 'name' => 'svc', 'status' => 'connected', 'tool_count' => 1, 'error' => nil }], doc['mcp_servers']
  end

  def test_list_tools_json_with_no_tools_is_an_empty_listing
    AIA::ToolLoader.stubs(:load_tools)
    AIA::ToolLoader.stubs(:filtered_tools).returns([])

    doc, = run_json(:handle_list_tools, OpenStruct.new(list_tools: true, mcp_list: nil, json_output: true))

    assert_equal true, doc['ok']
    assert_empty doc['tools']
    assert_empty doc['mcp_servers']
  end

  def test_json_failure_writes_error_document_and_raises
    AIA::ToolLoader.stubs(:load_tools).raises(AIA::ToolError, 'bad tool file')

    out, = capture_io do
      assert_raises(AIA::ListingError) do
        AIA::ConfigValidator.send(:handle_list_tools, OpenStruct.new(list_tools: true, json_output: true))
      end
    end

    assert_equal({ 'schema_version' => 1, 'command' => 'list-tools', 'ok' => false, 'error' => 'bad tool file' },
                 JSON.parse(out))
  end

  def test_json_output_predicate
    assert AIA::ConfigValidator.json_output?(OpenStruct.new(json_output: true))
    refute AIA::ConfigValidator.json_output?(OpenStruct.new)
    refute AIA::ConfigValidator.json_output?(Object.new)
  end
end

class CLIParserJsonFlagTest < Minitest::Test
  def error_for(options) = AIA::CLIParser.send(:json_flag_error, options)

  def test_parses_json_flag
    options = {}
    AIA::CLIParser.send(:create_option_parser, options).parse!(['--list-skills', '--json'])
    assert_equal true, options[:json_output]
  end

  def test_json_with_a_listing_is_fine
    assert_nil error_for({})
    %i[list_skills list_tools list_roles mcp_list].each { assert_nil error_for({ json_output: true, it => true }) }
  end

  def test_json_alone_is_an_error
    assert_equal '--json needs a listing option: --list-skills, --list-tools, --list-roles or --mcp-list',
                 error_for({ json_output: true })
  end

  def test_json_with_a_listing_that_has_no_json_form_is_an_error
    assert_equal '--json does not apply to --list-providers', error_for({ json_output: true, list_providers: true })
    assert_equal '--json does not apply to --list-models',
                 error_for({ json_output: true, list_skills: true, list_models: true })
  end

  def test_parse_reports_json_without_listing_and_exits
    original = ARGV.dup
    ARGV.replace(['--json'])
    AIA::CLIParser.expects(:exit).with(1)

    _, err = capture_io { AIA::CLIParser.parse }

    assert_equal "ERROR: --json needs a listing option: --list-skills, --list-tools, --list-roles or --mcp-list\n", err
  ensure
    ARGV.replace(original)
  end
end

class ConfigJsonOutputTest < Minitest::Test
  def test_cli_json_override_reaches_config
    assert_equal true, AIA::Config.new(overrides: { json_output: true }).json_output
  end
end

class RoleCatalogDataTest < Minitest::Test
  def test_catalog_for_missing_roles_dir
    Dir.mktmpdir do |dir|
      catalog = AIA::RoleCatalog.catalog(dir, 'roles')
      assert_equal({ dir: File.join(dir, 'roles'), dir_exists: false, extname: '.md', roles: [] }, catalog)
    end
  end
end
