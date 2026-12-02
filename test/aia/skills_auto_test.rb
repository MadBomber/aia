# frozen_string_literal: true

# test/aia/skills_auto_test.rb
#
# skills.mode: auto. The skill catalog is robot_lab's own AgentSkillCatalog
# on a temp directory standing in for ~/.prompts/skills, which is the only
# directory robot_lab 0.6.2 reads. Robots are built with the build options
# aia passes; no LLM call and no embedding is made.

require_relative '../test_helper'
require 'tmpdir'
require_relative '../../lib/aia'

class SkillsAutoTest < Minitest::Test
  def setup
    @root  = File.realpath(Dir.mktmpdir('skills_auto'))
    @lines = []
    write_skill('weather', 'Report the weather forecast for a city', script: true)
    write_skill('haiku', 'Write a haiku')
    @catalog = RobotLab::AgentSkillCatalog.new(@root)
    AIA::Extensions.reset!
    AIA::Extensions.notifier = ->(line) { @lines << line }
    AIA::Extensions.detector = ->(ext) { ext == :document_store }
    AIA::SkillsAuto.reset!
    AIA::SkillsAuto.catalog_reader = -> { @catalog }
    AIA::SkillsAuto.root_reader    = -> { @root }
  end

  def teardown
    AIA::SkillsAuto.reset!
    AIA::Extensions.reset!
    FileUtils.rm_rf(@root)
  end

  def write_skill(name, description, script: false)
    dir = File.join(@root, name)
    FileUtils.mkdir_p(File.join(dir, 'scripts'))
    File.write(File.join(dir, 'SKILL.md'), "---\nname: #{name}\ndescription: #{description}\n---\nUse #{name}.\n")
    return unless script

    path = File.join(dir, 'scripts', 'forecast.sh')
    File.write(path, "#!/bin/bash\n# Print a forecast\necho sunny\n")
    File.chmod(0o755, path)
  end

  def config(mode, dir: @root, skills: [], approval: 'ask')
    config = AIA::Config.new
    config.skills.mode = mode
    config.skills.dir = dir
    config.prompts.skills = skills
    config.tools.approval = approval
    config
  end

  def start(config) = AIA::SkillsAuto.start(config, notify: ->(line) { @lines << line })

  def test_inline_is_the_default_and_changes_nothing
    AIA::Extensions.loader = ->(_path) { flunk 'nothing should be required' }

    assert_equal 'inline', AIA::Config.new.skills.mode
    assert_empty start(config('inline'))
    assert_equal({}, AIA::SkillsAuto.build_options)
    assert_equal({ local_tools: [] }, AIA::Participants.build_options([]))
    assert_empty @lines
  end

  def test_auto_without_document_store_is_one_line_and_inline
    AIA::Extensions.detector = ->(_ext) { false }
    AIA::Extensions.loader   = ->(path) { raise LoadError, "cannot load such file -- #{path}" }

    assert_empty start(config('auto'))
    assert_equal 1, @lines.size
    assert_match(/\Askills.mode auto needs the robot_lab-document_store gem.*Using skills.mode inline\.\z/, @lines.first)
    assert_equal({}, AIA::SkillsAuto.build_options)
  end

  def test_auto_with_another_skills_dir_is_one_line_and_inline
    assert_empty start(config('auto', dir: '/somewhere/else'))

    assert_equal ["skills.mode auto works only with skills in #{@root} (robot_lab reads AgentSkills from there alone), " \
                  'and skills.dir is /somewhere/else. Using skills.mode inline.'], @lines
  end

  def test_auto_offers_every_skill_not_pasted_inline
    ids = start(config('auto', skills: ['haiku']))

    assert_equal ['weather'], ids
    assert_equal({ skills: ['weather'] }, AIA::SkillsAuto.build_options)
    assert_equal [:document_store], AIA::Extensions.active
    assert_equal ["skills.mode auto: robot_lab matches 1 skill in #{@root} to each message; " \
                  'their scripts run after tools.approval (ask), unconfined (see sandbox.enabled).'], @lines
  end

  def test_a_rejected_script_withholds_its_skill_with_one_line
    cfg = config('auto')
    cfg.tools.rejected = ['FORE']

    assert_equal ['haiku'], start(cfg)
    assert_equal 'skills.mode auto: not offering weather, whose scripts --allowed-tools or --rejected-tools filter out.',
                 @lines.first
  end

  def test_an_allowed_list_without_the_script_withholds_its_skill
    cfg = config('auto')
    cfg.tools.allowed = ['read_file']

    assert_equal ['haiku'], start(cfg)
    cfg.tools.allowed = ['forecast']
    AIA::SkillsAuto.reset!
    AIA::SkillsAuto.catalog_reader = -> { @catalog }
    AIA::SkillsAuto.root_reader    = -> { @root }

    assert_equal %w[haiku weather], start(cfg).sort
  end

  def test_build_options_leave_out_a_robots_own_skills
    start(config('auto'))

    assert_equal({ skills: ['weather'] }, AIA::SkillsAuto.build_options(['haiku']))
    assert_equal({ skills: ['haiku'] }, AIA::SkillsAuto.build_options([File.join(@root, 'weather')]))
    assert_empty AIA::SkillsAuto.build_options(%w[haiku weather])
  end

  def test_inline_skills_are_matched_by_name_folder_or_path
    skills = @catalog.all

    assert_equal ['haiku'], AIA::SkillsAuto.offered(skills, [File.join(@root, 'weather')]).map(&:name)
    assert_empty AIA::SkillsAuto.offered(skills, %w[weather haiku])
  end

  def test_skill_scripts_need_approval
    start(config('auto'))

    tools = @catalog.find(:weather).script_tools
    assert_equal ['forecast'], tools.map(&:name)
    assert(tools.all?(&:requires_approval?))
  end

  def test_the_note_says_when_scripts_are_confined
    AIA::Extensions.activate(:sandbox)
    start(config('auto', approval: 'approve'))

    assert_includes @lines.last, 'tools.approval (approve), confined by robot_lab-sandbox.'
  end

  def test_root_problem
    assert_nil AIA::SkillsAuto.root_problem(@root, "#{@root}/")
    assert_nil AIA::SkillsAuto.root_problem(@root, @root)
    assert_match(%r{works only with skills in /a}, AIA::SkillsAuto.root_problem('/b', '/a'))
  end

  def test_the_default_readers_are_robot_labs_catalog
    AIA::SkillsAuto.reset!

    assert_equal RobotLab::AgentSkillCatalog::SKILLS_ROOT.to_s, AIA::SkillsAuto.root_reader.call
    assert_same RobotLab::AgentSkillCatalog.instance, AIA::SkillsAuto.catalog_reader.call
  end

  # The chief is built with skills: and robot_lab holds the skill until a
  # message matches it (robot_lab's catalog is pointed at the temp root).
  def test_the_chief_is_built_with_the_skills
    require 'robot_lab/document_store'
    start(config('auto'))
    RobotLab::AgentSkillCatalog.stubs(:instance).returns(@catalog)
    RobotLab::DocumentStore.any_instance.stubs(:store) # no embedding model
    aia_config = config('auto')
    aia_config.models = AIA::Config::TO_MODEL_SPECS.call(['gpt-4o-mini'])
    aia_config.flags.no_mcp = true
    AIA::ToolLoader.stubs(:filtered_tools).returns([])
    AIA.stubs(:mcp_manager).returns(nil)

    robot = AIA::RobotBuilder.build(aia_config, namer: AIA::RobotNamer.new(first_name: 'Tobor'))

    assert_equal %i[haiku weather], robot.skills.sort
    assert_equal %w[haiku weather], robot.instance_variable_get(:@pending_agent_skills).map(&:name).sort
    assert_empty robot.local_tools
  end

  # Recruits, and crewmates a resumed session recruits again, are built with
  # the skills too, less the ones pasted into their own system prompt.
  def test_recruits_and_resumed_crewmates_get_the_skills
    require 'robot_lab/document_store'
    aia_config = config('auto')
    start(aia_config)
    RobotLab::AgentSkillCatalog.stubs(:instance).returns(@catalog)
    RobotLab::DocumentStore.any_instance.stubs(:store)
    aia_config.models = AIA::Config::TO_MODEL_SPECS.call(['gpt-4o-mini'])
    aia_config.flags.no_mcp = true
    aia_config.loaded_tools = []
    AIA.stubs(:config).returns(aia_config)
    AIA.stubs(:mcp_manager).returns(nil)
    AIA::ToolLoader.stubs(:filtered_tools).returns([])
    RobotLab.stubs(:hooks).returns(RobotLab::HookRegistry.new)
    AIA.client = AIA::RobotFactory.build(aia_config)

    recruit = AIA::Crew.recruit(name: 'poet', skills: ['haiku'])
    AIA::SessionRestorer.restore(AIA.client, { 'robots' => { 'Ada' => { 'model' => 'gpt-4o-mini', 'recruit' => true, 'messages' => [] } } })
    ada = AIA.client.crew.find { it.name == 'Ada' }

    assert_equal [:weather], recruit.skills
    assert_equal %i[haiku weather], ada.skills.sort
  ensure
    AIA.client = nil
  end
end
