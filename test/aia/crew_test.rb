# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../../lib/aia'

class CrewTest < Minitest::Test
  def setup
    @chief = stub_robot('Tobor')
    @chief.stubs(:model).returns('gpt-4o-mini')
    @chief.stubs(:provider).returns(nil)
    AIA.stubs(:config).returns(AIA::Config.new)
    # The chief exposes its tools/MCP so recruits can inherit them.
    @chief.stubs(:respond_to?).with(:local_tools).returns(true)
    @chief.stubs(:local_tools).returns([])
    @chief.stubs(:respond_to?).with(:mcp_config).returns(true)
    @chief.stubs(:mcp_config).returns(:none)

    @crew  = mock('crew') # the Network behind AIA.client
    @crew.stubs(:chief).returns(@chief)
    @crew.stubs(:crew).returns([@chief])
    @crew.stubs(:respond_to?).with(:add_robot).returns(true)
    AIA.stubs(:client).returns(@crew)
    AIA::ToolApprover.stubs(:options).returns({}) # covered by test_recruit_passes_tool_approval_options
  end

  def teardown
    AIA.unstub(:config)
  end

  def test_recruit_on_a_provider_with_its_own_tools_drops_both_tool_sources
    @chief.stubs(:local_tools).returns([:tool])
    @chief.stubs(:mcp_config).returns([{ name: 'server' }])
    AIA::ProviderRegistry.stubs(:providers).returns('agent' => stub(accepts_tools?: false))
    AIA::RobotFactory.stubs(:ensure_provider_loaded)
    AIA::RobotFactory.expects(:notice_tools_dropped).with('agent', ['tools', 'MCP servers'])
    helper = stub_robot('helper')
    expected = has_entries(local_tools: [], mcp: [], model: 'default', provider: 'agent')
    @chief.expects(:spawn).with(expected).returns(helper)
    @crew.expects(:add_robot).with(helper)

    AIA::Crew.recruit(name: 'helper', model: 'default', provider: 'agent')
  end

  def test_explicit_cloud_model_clears_the_chiefs_local_provider
    @chief.stubs(:provider).returns('ollama')
    helper = stub_robot('helper')
    expected = has_entries(model: 'gpt-4o-mini', provider: nil, config: responds_with(:max_tokens, 32_767))
    @chief.expects(:spawn).with(expected).returns(helper)
    @crew.expects(:add_robot).with(helper)

    AIA::Crew.recruit(name: 'helper', model: 'gpt-4o-mini')
  end

  def test_recruit_passes_tool_approval_options
    approval = { tool_approval: :deny, on_tool_approval: -> { true } }
    AIA::ToolApprover.stubs(:options).returns(approval)
    helper = stub_robot('helper')
    @chief.expects(:spawn).with(name: 'helper', system_prompt: 'You are helper.', local_tools: [],
                                config: responds_with(:to_h, has_entries(approval))).returns(helper)
    @crew.expects(:add_robot).with(helper)

    AIA::Crew.recruit(name: 'helper')
  end

  def test_recruit_spawns_from_chief_with_model_and_adds_to_crew
    joker = stub_robot('joker')
    @chief.expects(:spawn).with(
      name: 'joker', system_prompt: 'You are funny', local_tools: [],
      model: 'qwen3.6:latest', provider: 'ollama', config: responds_with(:max_tokens, nil)
    ).returns(joker)
    @crew.expects(:add_robot).with(joker)

    result = AIA::Crew.recruit(
      name: 'joker', model: 'qwen3.6:latest', provider: 'ollama', system_prompt: 'You are funny'
    )

    assert_equal joker, result
  end

  def test_recruit_inherits_model_and_defaults_prompt_when_absent
    helper = stub_robot('helper')
    @chief.expects(:spawn).with(name: 'helper', system_prompt: 'You are helper.', local_tools: [],
                                config: instance_of(RobotLab::RunConfig)).returns(helper)
    @crew.expects(:add_robot).with(helper)

    AIA::Crew.recruit(name: 'helper')
  end

  def test_recruit_inherits_chief_tools_and_mcp
    tool    = mock('file_tool')
    servers = [mock('github_server')]
    @chief.stubs(:local_tools).returns([tool])
    @chief.stubs(:mcp_config).returns(servers)

    recruit = stub_robot('helper')
    @chief.expects(:spawn)
          .with(name: 'helper', system_prompt: 'You are helper.', local_tools: [tool], mcp: servers,
                config: instance_of(RobotLab::RunConfig))
          .returns(recruit)
    @crew.expects(:add_robot).with(recruit)

    AIA::Crew.recruit(name: 'helper')
  end

  def test_recruit_with_skills_uses_skill_content_as_system_prompt
    AIA::SkillUtils.stubs(:skills_base_dir).returns('/skills')
    AIA::SkillUtils.stubs(:find_skill_dir).with('security', '/skills').returns('/skills/security')
    AIA::SkillUtils.stubs(:load_skills_content).with(%w[security], '/skills').returns('Audit for vulns.')

    reviewer = stub_robot('reviewer')
    @chief.expects(:spawn).with(name: 'reviewer', system_prompt: 'Audit for vulns.', local_tools: [],
                                config: instance_of(RobotLab::RunConfig)).returns(reviewer)
    @crew.expects(:add_robot).with(reviewer)

    AIA::Crew.recruit(name: 'reviewer', skills: %w[security])
  end

  def test_recruit_with_unknown_skill_raises
    AIA.stubs(:config).returns(Object.new)
    AIA::SkillUtils.stubs(:skills_base_dir).returns('/skills')
    AIA::SkillUtils.stubs(:find_skill_dir).with('ghost', '/skills').returns(nil)

    error = assert_raises(AIA::CrewError) { AIA::Crew.recruit(name: 'x', skills: %w[ghost]) }
    assert_match(/Skill\(s\) not found: ghost/, error.message)
  end

  def test_reskill_builds_then_replaces_the_member_preserving_model
    larry = stub_robot('larry')
    larry.stubs(:model).returns('qwen3.6:latest')
    larry.stubs(:provider).returns('ollama')
    @crew.stubs(:crew).returns([@chief, larry])
    robots = { 'Tobor' => @chief, 'larry' => larry, 'other' => stub_robot('other') }
    @crew.stubs(:robots).returns(robots)
    new_larry = stub_robot('larry')
    @chief.expects(:spawn).with(has_entries(name: 'larry', model: 'qwen3.6:latest',
                                           provider: 'ollama', system_prompt: 'Test code.'))
          .returns(new_larry)
    @crew.expects(:remove_robot).never
    @crew.expects(:add_robot).never

    assert_same new_larry, AIA::Crew.reskill('larry', system_prompt: 'Test code.')
    assert_same new_larry, robots['larry']
    assert_equal %w[Tobor larry other], robots.keys
  end

  def test_reskill_keeps_the_member_when_a_skill_is_unknown
    helper = stub_robot('helper')
    helper.stubs(:model).returns('gpt-4o-mini')
    helper.stubs(:provider).returns(nil)
    @crew.stubs(:crew).returns([@chief, helper])
    robots = { 'Tobor' => @chief, 'helper' => helper }
    @crew.stubs(:robots).returns(robots)
    AIA::SkillUtils.stubs(:skills_base_dir).returns('/skills')
    AIA::SkillUtils.stubs(:find_skill_dir).with('ghost', '/skills').returns(nil)
    @crew.expects(:remove_robot).never
    @crew.expects(:add_robot).never

    error = assert_raises(AIA::CrewError) { AIA::Crew.reskill('helper', skills: %w[ghost]) }

    assert_match(/Skill\(s\) not found: ghost/, error.message)
    assert_same helper, robots['helper']
  end

  def test_reskill_keeps_the_member_when_spawning_fails
    helper = stub_robot('helper')
    helper.stubs(:model).returns('gpt-4o-mini')
    helper.stubs(:provider).returns(nil)
    @crew.stubs(:crew).returns([@chief, helper])
    robots = { 'Tobor' => @chief, 'helper' => helper }
    @crew.stubs(:robots).returns(robots)
    @chief.expects(:spawn).raises(RuntimeError, 'model failed to load')
    @crew.expects(:remove_robot).never
    @crew.expects(:add_robot).never

    error = assert_raises(RuntimeError) { AIA::Crew.reskill('helper') }

    assert_equal 'model failed to load', error.message
    assert_same helper, robots['helper']
  end

  def test_reskill_rejects_the_chief
    error = assert_raises(AIA::CrewError) { AIA::Crew.reskill('Tobor') }
    assert_match(/chief/, error.message)
  end

  def test_reskill_rejects_unknown_member
    error = assert_raises(AIA::CrewError) { AIA::Crew.reskill('ghost') }
    assert_match(/No crewmate/, error.message)
  end

  def test_recruit_rejects_duplicate_name
    @crew.stubs(:crew).returns([@chief, stub_robot('joker')])

    error = assert_raises(AIA::CrewError) { AIA::Crew.recruit(name: 'joker') }
    assert_match(/already exists/, error.message)
  end

  def test_recruit_rejects_reserved_crew_name
    error = assert_raises(AIA::CrewError) { AIA::Crew.recruit(name: 'crew') }
    assert_match(/reserved/, error.message)
  end

  def test_recruit_accepts_hyphenated_name
    helper = stub_robot('code-reviewer')
    @chief.expects(:spawn).with(name: 'code-reviewer', system_prompt: 'You are code-reviewer.', local_tools: [],
                                config: instance_of(RobotLab::RunConfig)).returns(helper)
    @crew.expects(:add_robot).with(helper)

    assert_equal helper, AIA::Crew.recruit(name: 'code-reviewer')
  end

  def test_recruit_rejects_name_that_cannot_be_mentioned
    error = assert_raises(AIA::CrewError) { AIA::Crew.recruit(name: 'code.reviewer') }
    assert_match(/letters, digits, '_' and '-'/, error.message)
  end

  def test_recruit_requires_a_crew
    AIA.stubs(:client).returns(Object.new) # no #add_robot

    error = assert_raises(AIA::CrewError) { AIA::Crew.recruit(name: 'x') }
    assert_match(/not a crew/, error.message)
  end

  def test_reskill_rejects_a_roster_robot
    robots = add_roster_robot('Virtuoso')
    @chief.expects(:spawn).never

    error = assert_raises(AIA::CrewError) { AIA::Crew.reskill('Virtuoso') }

    assert_match(/part of the model roster/, error.message)
    assert_equal %w[gpt-4o-mini claude-opus-4-7], robots.keys
  end

  def test_drop_rejects_a_roster_robot
    add_roster_robot('Virtuoso')
    @crew.expects(:remove_robot).never

    error = assert_raises(AIA::CrewError) { AIA::Crew.drop('virtuoso') }

    assert_match(/'Virtuoso' is part of the model roster/, error.message)
  end

  def test_drop_removes_member
    joker = stub_robot('joker')
    @crew.stubs(:crew).returns([@chief, joker])
    @crew.stubs(:robots).returns('Tobor' => @chief, 'joker' => joker)
    @crew.expects(:remove_robot).with('joker').returns(joker)

    AIA::Crew.drop('joker')
  end

  def test_drop_rejects_the_chief
    error = assert_raises(AIA::CrewError) { AIA::Crew.drop('Tobor') }
    assert_match(/chief/, error.message)
  end

  def test_drop_rejects_unknown_member
    error = assert_raises(AIA::CrewError) { AIA::Crew.drop('ghost') }
    assert_match(/No crewmate/, error.message)
  end

  private

  # Robots from `-m a,b` are registered by model ID instead of name.
  def add_roster_robot(name)
    robot = stub_robot(name)
    robots = { 'gpt-4o-mini' => @chief, 'claude-opus-4-7' => robot }
    @crew.stubs(:crew).returns(robots.values)
    @crew.stubs(:robots).returns(robots)
    robots
  end

  def stub_robot(name)
    robot = mock(name)
    robot.stubs(:name).returns(name)
    robot
  end
end
