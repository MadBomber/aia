# frozen_string_literal: true

require_relative '../test_helper'
require 'ostruct'
require 'tmpdir'

# Load MywayConfig and AIA config
require 'myway_config'
require_relative '../../lib/aia/config/model_spec'
require_relative '../../lib/aia/config'

class ConfigTest < Minitest::Test
  def setup
    # Reset any cached config state
    @original_env = ENV.to_h.dup
  end

  def teardown
    # Restore original environment
    ENV.clear
    @original_env.each { |k, v| ENV[k] = v }
  end

  def test_config_creation
    # Test that Config can be instantiated
    config = AIA::Config.new
    assert_instance_of AIA::Config, config
  end

  def test_mcp_servers_environment_array_replaces_yaml_and_appears_in_dump
    Dir.mktmpdir do |dir|
      ENV['XDG_CONFIG_HOME'] = dir
      FileUtils.mkdir_p(File.join(dir, 'aia'))
      File.write(File.join(dir, 'aia', 'aia.yml'), "mcp_servers:\n  - name: yaml-server\n    command: yaml-command\n")
      ENV.delete('AIA_MCP_SERVERS')
      assert_equal [{ name: 'yaml-server', command: 'yaml-command' }], AIA::Config.new.mcp_servers

      ENV['AIA_MCP_SERVERS'] = '[{"name":"env-server","command":"env-command","env":{"UPPER_CASE":"one"}},"Plugins::Server"]'
      config = AIA::Config.new(overrides: { dump_file: File.join(dir, 'dump.yml') })
      capture_io { AIA::ConfigValidator.handle_dump_config(config) }
      assert_equal [
        { 'name' => 'env-server', 'command' => 'env-command', 'env' => { 'UPPER_CASE' => 'one' } }, 'Plugins::Server'
      ], YAML.safe_load_file(config.dump_file, permitted_classes: [Symbol])['mcp_servers']

      ENV['AIA_MCP_SERVERS'] = '[]'
      assert_empty AIA::Config.new.mcp_servers

      ENV['AIA_MCP_SERVERS'] = 'invalid-json'
      assert_equal [{ name: 'yaml-server', command: 'yaml-command' }],
                   AIA::Config.new(overrides: { extra_config_file: File.join(dir, 'aia', 'aia.yml') }).mcp_servers
    end
  end

  def test_mcp_servers_environment_rejects_invalid_json_and_entry_types
    {
      '' => 'contains invalid JSON',
      'malformed-private-text' => 'contains invalid JSON',
      '{}' => 'must be a JSON array',
      'null' => 'must be a JSON array',
      '"Plugins::Server"' => 'must be a JSON array',
      '[true]' => 'entry 1 must be a server object or a Ruby class name',
      '[{},"bad class name"]' => 'entry 2 must be a server object or a Ruby class name'
    }.each do |raw, expected|
      ENV['AIA_MCP_SERVERS'] = raw
      error = assert_raises(AIA::ConfigurationError) { AIA::Config.new }
      assert_includes error.message, "AIA_MCP_SERVERS #{expected}"
      refute_includes error.message, 'malformed-private-text'
    end

    ENV.delete('AIA_MCP_SERVERS')
    ENV['AIA_MCP_SERVERS__NAME'] = 'invalid'
    error = assert_raises(AIA::ConfigurationError) { AIA::Config.new }
    assert_equal 'Set AIA_MCP_SERVERS to one JSON array of server definitions.', error.message
  end

  def test_config_has_llm_section
    config = AIA::Config.new
    assert_respond_to config, :llm
    assert_instance_of MywayConfig::ConfigSection, config.llm
  end

  def test_config_has_prompts_section
    config = AIA::Config.new
    assert_respond_to config, :prompts
    assert_instance_of MywayConfig::ConfigSection, config.prompts
  end

  def test_config_has_flags_section
    config = AIA::Config.new
    assert_respond_to config, :flags
    assert_instance_of MywayConfig::ConfigSection, config.flags
  end

  def test_config_has_tool_filter_section
    config = AIA::Config.new
    assert_respond_to config, :tool_filter
  end

  def test_tool_filter_timeout_s_default_is_10
    config = AIA::Config.new
    assert_equal 10, config.tool_filter.timeout_s
  end

  def test_config_has_default_temperature
    config = AIA::Config.new
    assert config.llm.key?(:temperature), "LLM section should have temperature"
    assert_kind_of Numeric, config.llm.temperature
  end

  def test_config_has_default_max_tokens
    config = AIA::Config.new
    assert config.llm.key?(:max_tokens), "LLM section should have max_tokens"
    assert_kind_of Integer, config.llm.max_tokens
  end

  def test_config_nested_llm_section
    config = AIA::Config.new

    # Test LLM section has expected keys
    assert config.llm.key?(:temperature), "LLM section should have temperature key"
    assert config.llm.key?(:max_tokens), "LLM section should have max_tokens key"
  end

  def test_config_nested_prompts_section
    config = AIA::Config.new

    # Test prompts section has expected keys
    assert config.prompts.key?(:dir), "Prompts section should have dir key"
    assert config.prompts.key?(:roles_prefix), "Prompts section should have roles_prefix key"
    assert config.prompts.key?(:skills), "Prompts section should have skills key"
  end

  def test_prompts_skills_defaults_to_empty_array
    config = AIA::Config.new
    assert_equal [], config.prompts.skills
  end

  def test_skills_dir_defaults_to_prompts_skills_subdir
    config = AIA::Config.new
    assert config.skills.respond_to?(:dir)
    assert_match(%r{/\.prompts/skills$}, config.skills.dir)
  end

  def test_config_nested_flags_section
    config = AIA::Config.new

    # Test flags section has expected keys
    assert config.flags.key?(:chat), "Flags section should have chat key"
    assert config.flags.key?(:debug), "Flags section should have debug key"
    assert config.flags.key?(:verbose), "Flags section should have verbose key"
  end

  def test_config_to_h
    config = AIA::Config.new
    hash = config.to_h

    assert_instance_of Hash, hash
    assert hash.key?(:llm)
    assert hash.key?(:prompts)
    assert hash.key?(:flags)
    assert hash.key?(:models)
  end

  def test_models_array
    config = AIA::Config.new
    assert_respond_to config, :models
    assert_kind_of Array, config.models
  end

  def test_pipeline_array
    config = AIA::Config.new
    assert_respond_to config, :pipeline
    assert_kind_of Array, config.pipeline
  end

  def test_context_files_array
    config = AIA::Config.new
    assert_respond_to config, :context_files
    assert_kind_of Array, config.context_files
  end

  def test_plugins_dir_defaults_to_nil
    with_plugins_dir_env(nil) do
      config = AIA::Config.new
      assert_nil config.paths.plugins_dir
    end
  end

  def test_plugins_dir_override_sets_paths_plugins_dir
    config = AIA::Config.new(overrides: { plugins_dir: '/tmp/aia_plugins' })
    assert_equal '/tmp/aia_plugins', config.paths.plugins_dir
  end

  def test_plugins_dir_uses_aia_plugins_dir_env_var
    with_plugins_dir_env('/tmp/env_plugins') do
      config = AIA::Config.new
      assert_equal '/tmp/env_plugins', config.paths.plugins_dir
    end
  end

  def test_plugins_dir_env_var_expands_tilde_path
    with_plugins_dir_env('~/env_plugins') do
      config = AIA::Config.new
      assert_equal File.expand_path('~/env_plugins'), config.paths.plugins_dir
    end
  end

  # Runs the block with AIA_PLUGINS_DIR set to +value+ (unset when nil) and
  # restores whatever the developer's shell had exported afterwards, so these
  # tests neither see nor clobber the real environment.
  def with_plugins_dir_env(value)
    saved = ENV.fetch('AIA_PLUGINS_DIR', nil)
    value.nil? ? ENV.delete('AIA_PLUGINS_DIR') : ENV['AIA_PLUGINS_DIR'] = value
    yield
  ensure
    saved.nil? ? ENV.delete('AIA_PLUGINS_DIR') : ENV['AIA_PLUGINS_DIR'] = saved
  end

  def test_runtime_attributes
    config = AIA::Config.new

    # Test runtime attrs can be set
    config.prompt_id = 'test_prompt'
    assert_equal 'test_prompt', config.prompt_id

    config.tool_names = 'tool1, tool2'
    assert_equal 'tool1, tool2', config.tool_names
  end

  def test_mcp_use_defaults_to_empty_array
    config = AIA::Config.new
    assert_respond_to config, :mcp_use
    assert_kind_of Array, config.mcp_use
    assert_empty config.mcp_use
  end

  def test_mcp_skip_defaults_to_empty_array
    config = AIA::Config.new
    assert_respond_to config, :mcp_skip
    assert_kind_of Array, config.mcp_skip
    assert_empty config.mcp_skip
  end

  def test_mcp_use_override
    config = AIA::Config.new(overrides: { mcp_use: ['github'] })
    assert_equal ['github'], config.mcp_use
  end

  def test_mcp_skip_override
    config = AIA::Config.new(overrides: { mcp_skip: ['playwright'] })
    assert_equal ['playwright'], config.mcp_skip
  end

  def test_mcp_list_runtime_attribute
    config = AIA::Config.new
    assert_respond_to config, :mcp_list
    assert_nil config.mcp_list

    config.mcp_list = true
    assert_equal true, config.mcp_list
  end

  def test_to_h_includes_mcp_use_and_skip
    config = AIA::Config.new
    hash = config.to_h
    assert hash.key?(:mcp_use)
    assert hash.key?(:mcp_skip)
  end

  # =========================================================================
  # Extra config file tests (-c / --config-file)
  # =========================================================================

  def test_extra_config_file_overrides_prompts_dir
    config_file = create_temp_config(<<~YAML)
      prompts:
        dir: /tmp/test_prompts
    YAML

    config = AIA::Config.new(overrides: { extra_config_file: config_file })
    assert_equal '/tmp/test_prompts', config.prompts.dir
  end

  def test_extra_config_file_overrides_model
    # Clear AIA_MODEL env var so it doesn't interfere
    original_model = ENV.delete('AIA_MODEL')

    config_file = create_temp_config(<<~YAML)
      models:
        - name: ollama/qwen3
    YAML

    config = AIA::Config.new(overrides: { extra_config_file: config_file })
    assert_equal 1, config.models.size
    assert_equal 'qwen3', config.models.first.name
    assert_equal 'ollama', config.models.first.provider
  ensure
    ENV['AIA_MODEL'] = original_model if original_model
  end

  def test_extra_config_file_preserves_unset_defaults
    config_file = create_temp_config(<<~YAML)
      llm:
        temperature: 0.2
    YAML

    config = AIA::Config.new(overrides: { extra_config_file: config_file })
    assert_equal 0.2, config.llm.temperature
    # max_tokens should still have its bundled default. Source the expected
    # value from the schema (single source of truth) so a future default
    # change doesn't silently rot this assertion.
    assert_equal AIA::Config.schema.dig(:llm, :max_tokens), config.llm.max_tokens
  end

  def test_extra_config_file_resets_to_defaults_not_user_config
    # Without -c, the user's personal config may set a custom model.
    # With -c, only bundled defaults + the config file should apply.
    original_model = ENV.delete('AIA_MODEL')

    config_file = create_temp_config(<<~YAML)
      llm:
        temperature: 0.1
    YAML

    config = AIA::Config.new(overrides: { extra_config_file: config_file })

    # Model should be the bundled default (gpt-4o-mini), not whatever
    # the user has in their personal ~/.config/aia/aia.yml
    assert_equal 'gpt-4o-mini', config.models.first.name
    # prompts.dir should be the bundled default, not a user override
    assert_equal File.expand_path('~/.prompts'), config.prompts.dir
  ensure
    ENV['AIA_MODEL'] = original_model if original_model
  end

  def test_extra_config_file_with_malformed_yaml_reports_and_exits
    config_file = create_temp_config("a: [1,\n")
    AIA::Config.any_instance.expects(:exit).with(1)

    _, err = capture_io do
      AIA::Config.new(overrides: { extra_config_file: config_file })
    end

    assert_match(/ERROR: Invalid config file #{Regexp.escape(config_file)}: .*line 2/, err)
  end

  def test_extra_config_file_with_non_mapping_yaml_reports_and_exits
    config_file = create_temp_config("- a\n")
    AIA::Config.any_instance.expects(:exit).with(1)

    _, err = capture_io do
      AIA::Config.new(overrides: { extra_config_file: config_file })
    end

    assert_match(/ERROR: Invalid config file #{Regexp.escape(config_file)}: expected a YAML mapping/, err)
  end

  def test_cli_overrides_take_precedence_over_extra_config
    config_file = create_temp_config(<<~YAML)
      llm:
        temperature: 0.2
    YAML

    config = AIA::Config.new(overrides: {
      extra_config_file: config_file,
      temperature: 0.9
    })
    assert_equal 0.9, config.llm.temperature
  end

  def test_extra_config_file_supports_defaults_wrapper
    config_file = create_temp_config(<<~YAML)
      defaults:
        llm:
          temperature: 0.3
    YAML

    config = AIA::Config.new(overrides: { extra_config_file: config_file })
    assert_equal 0.3, config.llm.temperature
  end

  def test_extra_config_file_stores_path
    config_file = create_temp_config(<<~YAML)
      llm:
        temperature: 0.5
    YAML

    config = AIA::Config.new(overrides: { extra_config_file: config_file })
    assert_equal File.expand_path(config_file), config.paths[:extra_config_file]
  end

  def test_extra_config_file_merges_flags
    config_file = create_temp_config(<<~YAML)
      flags:
        debug: true
    YAML

    config = AIA::Config.new(overrides: { extra_config_file: config_file })
    assert_equal true, config.flags.debug
    # chat should still have its default
    assert_equal false, config.flags.chat
  end

  def test_extra_config_file_missing_file_does_not_crash
    # exit is overridden in test_helper to not terminate;
    # verify config still initializes when file is missing
    original_stderr = $stderr
    $stderr = StringIO.new

    config = AIA::Config.new(overrides: { extra_config_file: '/nonexistent/path.yml' })
    assert_instance_of AIA::Config, config
  ensure
    $stderr = original_stderr
  end

  def test_track_pipeline_override_sets_flag
    config = AIA::Config.new(overrides: { track_pipeline: true })
    assert_equal true, config.flags.track_pipeline
  end

  def test_concurrent_auto_override_sets_concurrency
    config = AIA::Config.new(overrides: { concurrent_auto: true })
    assert_equal true, config.concurrency.auto
  end

  def test_track_pipeline_defaults_to_false
    config = AIA::Config.new
    assert_equal false, config.flags.track_pipeline
  end

  def test_concurrent_auto_defaults_to_false
    config = AIA::Config.new
    assert_equal false, config.concurrency.auto
  end

  def test_concurrency_section_exists
    config = AIA::Config.new
    assert_respond_to config, :concurrency
    assert_instance_of MywayConfig::ConfigSection, config.concurrency
  end

  def test_concurrency_in_to_h
    config = AIA::Config.new
    hash = config.to_h
    assert hash.key?(:concurrency)
    assert_equal false, hash[:concurrency][:auto]
  end

  private

  def create_temp_config(yaml_content)
    require 'tempfile'
    file = Tempfile.new(['aia_test_config', '.yml'])
    file.write(yaml_content)
    file.close
    @temp_files ||= []
    @temp_files << file
    file.path
  end
end

class ConfigDefaultProviderTest < Minitest::Test
  def test_provider_override_becomes_default_for_prefixless_models
    config = AIA::Config.new(overrides: { provider: 'lms', models: ['my-model'] })

    assert_equal 'lms', config.provider
    assert_equal 'lms', config.models.first.provider
    assert_equal 'my-model', config.models.first.name
  end

  def test_explicit_model_prefix_wins_over_default_provider
    config = AIA::Config.new(overrides: { provider: 'lms', models: ['ollama/llama3'] })

    assert_equal 'ollama', config.models.first.provider
    assert_equal 'llama3', config.models.first.name
  end

  def test_default_provider_applies_to_every_prefixless_model
    config = AIA::Config.new(overrides: { provider: 'lms', models: ['model-a', 'ollama/llama3', 'model-b'] })

    assert_equal %w[lms ollama lms], config.models.map(&:provider)
  end

  def test_models_keep_nil_provider_without_the_override
    config = AIA::Config.new(overrides: { models: ['my-model'] })

    assert_nil config.provider
    assert_nil config.models.first.provider
  end

  # Command-line values outrank the environment: `--provider` replaces the
  # provider of a model that came in through AIA_MODEL, prefix and all.
  def test_cli_provider_overrides_env_var_model_prefix
    original_model = ENV.fetch("AIA_MODEL", nil)
    ENV["AIA_MODEL"] = "lms/qwen3.8"

    config = AIA::Config.new(overrides: { provider: "claude_code" })

    assert_equal "claude_code", config.models.first.provider
    assert_equal "qwen3.8", config.models.first.name
  ensure
    original_model ? ENV["AIA_MODEL"] = original_model : ENV.delete("AIA_MODEL")
  end

  # ...and the config file.
  def test_cli_provider_overrides_config_file_model_prefix
    original_model = ENV.delete("AIA_MODEL")
    require "tempfile"
    file = Tempfile.new(["aia_test_config", ".yml"])
    file.write("models:\n  - name: ollama/llama3\n")
    file.close

    config = AIA::Config.new(overrides: { extra_config_file: file.path, provider: "lms" })

    assert_equal "lms", config.models.first.provider
    assert_equal "llama3", config.models.first.name
  ensure
    ENV["AIA_MODEL"] = original_model if original_model
    file&.unlink
  end

  # A bare model id that is also a provider slug ("mistral") means that
  # provider's default model only when no --provider is given. With
  # --provider it is an unprefixed model id like any other.
  def test_cli_provider_applies_to_bare_model_that_matches_a_provider_slug
    config = AIA::Config.new(overrides: { provider: "ollama", models: [{ name: "mistral" }] })

    assert_equal %w[ollama mistral], [config.models.first.provider, config.models.first.name]
  end

  def test_cli_provider_keeps_bare_env_model_name
    original_model = ENV.fetch("AIA_MODEL", nil)
    ENV["AIA_MODEL"] = "mistral"

    config = AIA::Config.new(overrides: { provider: "ollama" })

    assert_equal %w[ollama mistral], [config.models.first.provider, config.models.first.name]
  ensure
    original_model ? ENV["AIA_MODEL"] = original_model : ENV.delete("AIA_MODEL")
  end

  def test_bare_provider_name_without_cli_provider_means_default_model
    config = AIA::Config.new(overrides: { models: [{ name: "mistral" }] })

    assert_equal ["mistral", AIA::ModelSpec::DEFAULT_MODEL], [config.models.first.provider, config.models.first.name]
  end
end
