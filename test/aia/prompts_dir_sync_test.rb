require_relative '../test_helper'
require 'ostruct'
require 'tmpdir'
require_relative '../../lib/aia'

# Issue #147: AIA.config.prompts.dir is the only copy of the prompts
# directory. PromptHandler reads it on every use and PromptManager is pointed
# at it before every parse, so neither keeps a value from startup.
class PromptsDirSyncTest < Minitest::Test
  def setup
    @pm_before = { prompts_dir: PM.config.prompts_dir, shell: PM.config.shell, erb: PM.config.erb }
    @first_dir  = prompts_dir_with('first')
    @second_dir = prompts_dir_with('second')
    @config     = build_config(@first_dir)
    AIA.stubs(:config).returns(@config)
  end

  # PM's settings are global; put them back for the other tests.
  def teardown
    before = @pm_before
    PM.configure do |c|
      c.prompts_dir = before[:prompts_dir]
      c.shell       = before[:shell]
      c.erb         = before[:erb]
    end
    FileUtils.rm_rf([@first_dir, @second_dir])
    super
  end

  # --- PromptHandler.prompts_dir ---

  def test_prompts_dir_is_read_from_the_config_each_time
    assert_equal @first_dir, AIA::PromptHandler.prompts_dir

    @config.prompts.dir = @second_dir

    assert_equal @second_dir, AIA::PromptHandler.prompts_dir
  end

  def test_prompts_dir_is_nil_without_a_prompts_section
    AIA.stubs(:config).returns(OpenStruct.new)

    assert_nil AIA::PromptHandler.prompts_dir
  end

  # --- PromptHandler.sync_prompt_manager ---

  def test_sync_points_prompt_manager_at_the_configured_directory
    PM.configure { it.prompts_dir = 'prompts' }

    assert_equal @first_dir, AIA::PromptHandler.sync_prompt_manager
    assert_equal @first_dir, PM.config.prompts_dir
  end

  def test_sync_takes_an_explicit_directory
    assert_equal @second_dir, AIA::PromptHandler.sync_prompt_manager(@second_dir)
    assert_equal @second_dir, PM.config.prompts_dir
  end

  def test_sync_leaves_prompt_manager_alone_when_no_directory_is_configured
    PM.configure { it.prompts_dir = @first_dir }

    assert_nil AIA::PromptHandler.sync_prompt_manager(nil)
    assert_equal @first_dir, PM.config.prompts_dir
  end

  # --- PromptHandler follows the config ---

  def test_a_new_handler_points_prompt_manager_at_the_configured_directory
    PM.configure { it.prompts_dir = 'prompts' }

    AIA::PromptHandler.new

    assert_equal @first_dir, PM.config.prompts_dir
  end

  def test_fetch_prompt_follows_a_directory_changed_after_the_handler_was_built
    handler = AIA::PromptHandler.new
    assert_equal 'Greeting from first', handler.fetch_prompt('greet').to_s.strip

    @config.prompts.dir = @second_dir

    assert_equal 'Greeting from second', handler.fetch_prompt('greet').to_s.strip
    assert_equal @second_dir, PM.config.prompts_dir
  end

  def test_fetch_role_follows_a_directory_changed_after_the_handler_was_built
    handler = AIA::PromptHandler.new
    assert_equal 'Role from first', handler.fetch_role('expert').to_s.strip

    @config.prompts.dir = @second_dir

    assert_equal 'Role from second', handler.fetch_role('expert').to_s.strip
    assert_equal @second_dir, PM.config.prompts_dir
  end

  # robot_lab sets PM's directory to its own template path when its config
  # loads. Whenever that happens, the next parse puts aia's directory back.
  def test_fetch_prompt_restores_a_directory_that_something_else_overwrote
    handler = AIA::PromptHandler.new
    PM.configure { it.prompts_dir = 'prompts' }

    handler.fetch_prompt('greet')

    assert_equal @first_dir, PM.config.prompts_dir
  end

  # --- the other places that parse with PromptManager ---

  def test_configure_robot_lab_restores_the_prompt_manager_directory
    logger_before = RobotLab.config.logger
    AIA::LoggerManager.stubs(:configure_llm_logger)
    AIA::LoggerManager.stubs(:mcp_logger).returns(logger_before)
    AIA::RobotFactory.stubs(:configure_local_providers)
    AIA::RobotFactory.stubs(:configure_audio)
    AIA::ModelRegistry.stubs(:prepare)
    PM.configure { it.prompts_dir = 'prompts' }

    AIA::RobotFactory.send(:configure_robot_lab, @config)

    assert_equal @first_dir, PM.config.prompts_dir
  ensure
    RobotLab.config.logger = logger_before
  end

  def test_loading_a_role_for_the_system_prompt_syncs_prompt_manager
    PM.configure { it.prompts_dir = 'prompts' }

    content = AIA::SystemPromptAssembler.load_role_content(@config, 'expert')

    assert_equal 'Role from first', content.strip
    assert_equal @first_dir, PM.config.prompts_dir
  end

  def test_parsing_a_chat_prompt_string_syncs_prompt_manager
    PM.configure { it.prompts_dir = 'prompts' }
    chat_loop = AIA::ChatLoop.allocate

    assert_equal 'plain text', chat_loop.send(:parse_prompt_string, 'plain text').strip
    assert_equal @first_dir, PM.config.prompts_dir
  end

  private

  # A prompts directory holding greet.md and roles/expert.md, each naming +label+.
  def prompts_dir_with(label)
    dir = Dir.mktmpdir("aia_prompts_#{label}")
    FileUtils.mkdir_p(File.join(dir, 'roles'))
    File.write(File.join(dir, 'greet.md'), "Greeting from #{label}\n")
    File.write(File.join(dir, 'roles', 'expert.md'), "Role from #{label}\n")
    dir
  end

  def build_config(dir)
    OpenStruct.new(
      models: [OpenStruct.new(name: 'test-model')],
      llm: OpenStruct.new(temperature: 0.7, max_tokens: 2048, top_p: nil),
      flags: OpenStruct.new(chat: false, fuzzy: false, erb: false, shell: false),
      tools: OpenStruct.new(paths: []),
      context_files: [],
      pipeline: [],
      prompts: OpenStruct.new(dir: dir, extname: '.md', roles_prefix: 'roles', role: nil, parameter_regex: nil),
      prompt_id: 'greet'
    )
  end
end
