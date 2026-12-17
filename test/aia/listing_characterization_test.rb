# frozen_string_literal: true

require_relative '../test_helper'
require 'ostruct'
require 'tmpdir'
require 'fileutils'
require_relative '../../lib/aia'

# Byte-for-byte pins of the human output of --list-skills, --list-roles,
# --mcp-list and --list-tools. The listings gained JSON renderers that share
# their data-gathering with these; the human output must not change.
class ListingCharacterizationTest < Minitest::Test
  Tool = Struct.new(:name, :description)

  def setup
    @dir = Dir.mktmpdir('aia_listing')
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def write(relative, content)
    path = File.join(@dir, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
  end

  def test_skills_listing_output
    write('alpha/SKILL.md', "---\nname: alpha\ndescription: Does a | b.\nversion: 2\n---\nBody\n")
    write('bare/SKILL.md', "# no front matter\n")

    config = OpenStruct.new(skills: OpenStruct.new(dir: @dir))
    expected = <<~OUT.chomp
      ## alpha

      | Key | Value |
      |-----|-------|
      | name | alpha |
      | description | Does a \\| b. |
      | version | 2 |

      ## bare

      _No front matter found in SKILL.md_

      ## Problems

      - bare: SKILL.md has no front matter, so no name or description
    OUT

    # The listing above the Problems section is unchanged from before the
    # skills check; the section itself is new.
    assert_equal "#{expected}\n", AIA::SkillUtils.list_skills_markdown(config)
  end

  def test_clean_skills_listing_has_no_problems_section
    write('alpha/SKILL.md', "---\nname: alpha\ndescription: Does it.\n---\nBody\n")
    config = OpenStruct.new(skills: OpenStruct.new(dir: @dir))

    expected = "## alpha\n\n| Key | Value |\n|-----|-------|\n| name | alpha |\n| description | Does it. |\n"
    assert_equal expected, AIA::SkillUtils.list_skills_markdown(config)
  end

  def test_problems_section_follows_a_no_skills_message
    FileUtils.mkdir_p(File.join(@dir, 'empty'))
    config = OpenStruct.new(skills: OpenStruct.new(dir: @dir))

    assert_equal "No skills found in #{@dir}\nCreate subdirectories with a SKILL.md file to define skills.\n\n" \
                 "## Problems\n\n- empty: no SKILL.md; AIA cannot load this folder as a skill\n",
                 AIA::SkillUtils.list_skills_markdown(config)
  end

  def test_skills_listing_empty_and_missing_dir_output
    config = OpenStruct.new(skills: OpenStruct.new(dir: @dir))
    assert_equal "No skills found in #{@dir}\nCreate subdirectories with a SKILL.md file to define skills.",
                 AIA::SkillUtils.list_skills_markdown(config)

    missing = File.join(@dir, 'nope')
    config = OpenStruct.new(skills: OpenStruct.new(dir: missing))
    assert_equal "No skills directory found at #{missing}\nCreate this directory and add skill subdirectories to use skills.",
                 AIA::SkillUtils.list_skills_markdown(config)
  end

  def test_roles_listing_output
    write('roles/editor.md', "---\ndescription: Tightens prose\n---\nYou edit.")
    write('roles/lang/ruby.md', 'You know Ruby.')

    expected = <<~OUT.chomp
      ## editor

      | Key | Value |
      |-----|-------|
      | description | Tightens prose |

      ## lang/ruby

      | Key | Value |
      |-----|-------|

    OUT

    assert_equal expected, AIA::RoleCatalog.listing(@dir, 'roles')
  end

  def test_mcp_list_output
    config = OpenStruct.new(
      mcp_list: true, list_tools: nil, mcp_use: [], mcp_skip: [],
      mcp_servers: [
        { name: 'github', command: 'gh', args: %w[mcp serve], env: { 'TOKEN' => 'secret' } },
        { name: 'remote', url: 'https://example.test/mcp' },
        { command: 'anon' }
      ]
    )

    out, = capture_io { AIA::ConfigValidator.send(:handle_mcp_list, config) }

    assert_equal <<~OUT, out
      Configured MCP servers:

        github
          command: gh mcp serve

        remote
          url: https://example.test/mcp

        (unnamed)
          command: anon

    OUT
  end

  def test_list_tools_markdown_output
    out = list_tools_output(tty: false)

    assert_equal <<~OUT, out
      # Available Tools

      > 3 tools from 2 sources

      ## Local Tools (1)

      ### `date`

      Returns the date.
      #### Usage
      Call it.

      ## MCP: svc (2)

      ### `lookup`

      Find things.

      ### `blank`

    OUT
  end

  def test_list_tools_terminal_output
    out = list_tools_output(tty: true)

    assert_equal <<~OUT, out
      Local Tools:

        date
          Returns the date. # Usage Call it.

      MCP: svc (2 tools)

        lookup
          Find things.

        blank

    OUT
  end

  private

  def list_tools_output(tty:)
    local  = [Tool.new('date', "Returns the date.\n# Usage\nCall it.\n")]
    remote = [Tool.new('lookup', 'Find things.'), Tool.new('blank', '')]
    server = mock('mcp_server')
    server.stubs(:tools).returns(remote)
    server.stubs(:close)
    RobotLab::MCP.stubs(:build).returns(server)
    AIA::ToolLoader.stubs(:load_tools)
    AIA::ToolLoader.stubs(:filtered_tools).returns(local)

    config = OpenStruct.new(
      list_tools: true, mcp_list: true, mcp_use: [], mcp_skip: [],
      mcp_servers: [{ name: 'svc', command: 'svc-bin', args: [] }]
    )

    with_columns('80') do
      out, = capture_io do
        $stdout.stubs(:tty?).returns(tty)
        AIA::ConfigValidator.send(:handle_list_tools, config)
      end
      out
    end
  end

  def with_columns(value)
    old = ENV.fetch('COLUMNS', nil)
    ENV['COLUMNS'] = value
    yield
  ensure
    ENV['COLUMNS'] = old
  end
end
