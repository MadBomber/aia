# test/aia/directives/configuration_directives_test.rb

require_relative '../../test_helper'
require 'ostruct'
require 'stringio'

class ConfigurationDirectivesTest < Minitest::Test
  def setup
    @original_stdout = $stdout
    @captured_output = StringIO.new
    $stdout = @captured_output

    @test_config = OpenStruct.new(
      models: [OpenStruct.new(name: 'gpt-4o-mini', role: nil, instance: 1, internal_id: 'gpt-4o-mini')],
      prompts: OpenStruct.new(
        dir: '/tmp/test_prompts',
        roles_prefix: 'roles'
      ),
      flags: OpenStruct.new(
        debug: false,
        verbose: false,
        consensus: nil
      ),
      llm: OpenStruct.new(
        temperature: 0.7,
        top_p: 0.9
      )
    )
    AIA.stubs(:config).returns(@test_config)

    @instance = AIA::ConfigurationDirectives.new
  end

  def teardown
    $stdout = @original_stdout
    super
  end

  # --- model details ---

  def test_show_model_details_prints_prices_and_modalities
    @instance.send(:show_model_details, "gpt-4o")
    output = @captured_output.string

    refute_includes output, "Unable to fetch"
    assert_includes output, "Input cost: $2.5 per 1M tokens"
    assert_includes output, "Output cost: $10 per 1M tokens"
    assert_includes output, "Mode: text, image, pdf -> text"
  end

  # --- /model switching ---

  def test_model_switch_summarizes_history_by_default
    AIA::RobotFactory.expects(:rebuild).with(@test_config, history_mode: :summarize).returns(:new_client)
    AIA.expects(:client=).with(:new_client)

    assert_equal '', @instance.model(['claude-haiku-4-5'])
    assert_match(/Switching to claude-haiku-4-5 \(conversation: summarize\)/, @captured_output.string)
  end

  def test_model_switch_honors_model_switch_history_setting
    @test_config.model_switch_history = 'clean'
    AIA::RobotFactory.expects(:rebuild).with(@test_config, history_mode: :clean).returns(:new_client)
    AIA.expects(:client=).with(:new_client)

    @instance.model(['claude-haiku-4-5'])
    refute_match(/Switching to/, @captured_output.string)
  end

  # --- /config with no args ---

  def test_config_no_args_lists_all_config
    result = @instance.config([])
    assert_equal "", result
    # amazing_print outputs to stdout
    output = @captured_output.string
    refute_empty output
  end

  # --- /config with one arg ---

  def test_config_single_arg_shows_value
    result = @instance.config(['llm'])
    assert_equal "", result
    output = @captured_output.string
    refute_empty output
  end

  def test_config_single_arg_unknown_key_shows_nil
    result = @instance.config(['nonexistent_key'])
    assert_equal "", result
    output = @captured_output.string
    refute_empty output
  end

  def test_config_single_arg_resolves_nested_keys
    @instance.config(['llm.temperature'])
    @instance.config(['top_p'])
    @instance.temperature([])
    output = @captured_output.string.gsub(/\e\[[\d;]*m/, '')

    assert_includes output, '"llm.temperature" => 0.7'
    assert_includes output, '"top_p" => 0.9'
    assert_includes output, '"temperature" => 0.7'
  end

  # --- /config with key and value ---

  def test_config_value_keeps_embedded_equals
    @test_config.output = OpenStruct.new(file: nil)
    @instance.config(['output.file', 'notes=v2.md'])
    assert_equal 'notes=v2.md', @test_config.output.file
  end

  def test_config_key_equals_value_form_still_works
    @instance.config(['llm.temperature', '=', '0.9'])
    assert_in_delta 0.9, @test_config.llm.temperature
  end

  def test_config_sets_value
    # OpenStruct responds to any setter, so this should set the value
    result = @instance.config(%w[llm new_value])
    assert_equal "", result
  end

  def test_config_sets_boolean_value_true
    # AIA has a debug? method, so 'debug' is treated as boolean
    result = @instance.config(%w[debug true])
    assert_equal "", result
  end

  def test_config_sets_boolean_value_false
    # AIA has a verbose? method, so 'verbose' is treated as boolean
    result = @instance.config(%w[verbose no])
    assert_equal "", result
  end

  def test_config_unknown_option_warns
    # Use a Struct-based config that does NOT respond to arbitrary setters
    strict_config = Struct.new(:models, :prompts, :flags, :llm, keyword_init: true).new(
      models: [], prompts: nil, flags: nil, llm: nil
    )
    AIA.stubs(:config).returns(strict_config)

    _, err = capture_io { @instance.config(%w[bogus value]) }
    assert_includes err, "Unknown config option 'bogus'"
  end

  # --- /cfg alias ---

  def test_cfg_alias_exists
    assert_equal @instance.method(:config).original_name,
                 @instance.method(:cfg).original_name
  end

  # --- /temperature ---

  def test_temperature_rejects_non_numeric_value
    real_config = AIA::Config.new
    AIA.stubs(:config).returns(real_config)
    original = real_config.llm.temperature

    _, stderr = capture_io { @instance.temperature(['hot']) }

    assert_equal original, real_config.llm.temperature
    assert_includes stderr, "'temperature' needs a number, got 'hot'"
  end

  def test_config_rejects_non_numeric_max_tokens
    @test_config.llm.max_tokens = 4096
    _, stderr = capture_io { @instance.config(['llm.max_tokens', '=', 'lots']) }

    assert_equal 4096, @test_config.llm.max_tokens
    assert_includes stderr, "'llm.max_tokens' needs a number, got 'lots'"
  end

  # --- robot: guards ---

  # The "applies to robots built from now on" note comes from RobotSync,
  # which the chat loop runs right after the directive (see RobotSyncTest).
  def test_config_sets_a_robot_guard
    real_config = AIA::Config.new
    AIA.stubs(:config).returns(real_config)

    out, = capture_io { @instance.config(['robot.max_tool_rounds', '5']) }

    assert_equal 5, real_config.robot.max_tool_rounds
    refute_includes out, 'applies to robots'
  end

  def test_config_none_removes_a_robot_limit
    real_config = AIA::Config.new
    AIA.stubs(:config).returns(real_config)
    real_config.robot.token_budget = 5000
    real_config.robot.cost_budget  = 1.0
    real_config.robot.max_tool_rounds = 9

    capture_io do
      @instance.config(['robot.token_budget', 'none'])
      @instance.config(%w[cost_budget off])
      @instance.config(['robot.max_tool_rounds', '~'])
    end

    assert_nil real_config.robot.token_budget
    assert_nil real_config.robot.cost_budget
    assert_nil real_config.robot.max_tool_rounds
  end

  def test_config_off_turns_auto_compact_off
    real_config = AIA::Config.new
    AIA.stubs(:config).returns(real_config)
    real_config.robot.auto_compact = 'context_window'

    capture_io { @instance.config(['robot.auto_compact', 'off']) }

    assert_equal 'none', real_config.robot.auto_compact
  end

  def test_config_false_turns_the_output_file_off
    real_config = AIA::Config.new
    AIA.stubs(:config).returns(real_config)

    capture_io { @instance.config(%w[output.file false]) }
    assert_equal false, real_config.output.file

    capture_io { @instance.config(%w[output out.md]) }
    assert_equal 'out.md', real_config.output.file
  end

  def test_config_flat_robot_key_is_typed
    real_config = AIA::Config.new
    AIA.stubs(:config).returns(real_config)

    capture_io { @instance.config(%w[cost_budget 0.75]) }

    assert_in_delta 0.75, real_config.robot.cost_budget
  end

  def test_config_rejects_an_invalid_robot_guard
    real_config = AIA::Config.new
    AIA.stubs(:config).returns(real_config)

    out, err = capture_io { @instance.config(['robot.auto_compact', 'sometimes']) }

    assert_equal 'none', real_config.robot.auto_compact
    assert_includes err, 'Warning: robot.auto_compact must be none or context_window'
    refute_includes out, 'applies to robots'
  end

  def test_config_rejects_a_negative_budget
    real_config = AIA::Config.new
    AIA.stubs(:config).returns(real_config)

    _, err = capture_io { @instance.config(['robot.token_budget', '-5']) }

    assert_nil real_config.robot.token_budget
    assert_includes err, 'robot.token_budget must be a positive whole number'
  end

  def test_config_non_robot_key_prints_no_note
    out, = capture_io { @instance.config(['llm.temperature', '0.2']) }

    refute_includes out, 'applies to robots'
  end

  def test_temperature_delegates_to_config
    # temperature prepends 'temperature' to args and calls config
    @instance.expects(:config).with(['temperature', '0.5'], nil)
    @instance.temperature(['0.5'])
  end

  def test_temp_alias_exists
    assert_equal @instance.method(:temperature).original_name,
                 @instance.method(:temp).original_name
  end

  # --- /top_p ---

  def test_top_p_delegates_to_config
    @instance.expects(:config).with(['top_p', '0.8'], nil)
    @instance.top_p(['0.8'])
  end

  def test_topp_alias_exists
    assert_equal @instance.method(:top_p).original_name,
                 @instance.method(:topp).original_name
  end

  # --- /cost ---

  def test_cost_no_tracker
    AIA.stubs(:session_tracker).returns(nil)
    result = @instance.cost
    assert_equal '', result
    assert_match(/No session tracker/, @captured_output.string)
  end

  def test_cost_no_turns
    tracker = AIA::SessionTracker.new
    AIA.stubs(:session_tracker).returns(tracker)
    @test_config.stubs(:output).returns(OpenStruct.new(file: nil))

    result = @instance.cost
    assert_equal '', result
    assert_match(/No turns recorded/, @captured_output.string)
  end

  def test_cost_outputs_csv_with_header
    tracker = AIA::SessionTracker.new
    tracker.instance_variable_get(:@turns) << {
      model: 'gpt-4o-mini',
      input_tokens: 100,
      output_tokens: 50,
      tokens: 150,
      cost: 0.00025,
      elapsed: 2.3,
      timestamp: Time.now
    }
    tracker.instance_variable_get(:@turns) << {
      model: 'claude-sonnet-4',
      input_tokens: 200,
      output_tokens: 80,
      tokens: 280,
      cost: 0.001,
      elapsed: 4.1,
      timestamp: Time.now
    }
    AIA.stubs(:session_tracker).returns(tracker)
    @test_config.stubs(:output).returns(OpenStruct.new(file: nil))

    result = @instance.cost
    assert_equal '', result

    output = @captured_output.string
    lines = output.strip.split("\n")

    assert_equal 'model,input_tokens,output_tokens,total_tokens,cost,elapsed', lines[0]
    assert_match(/^gpt-4o-mini,100,50,150,/, lines[1])
    assert_match(/^claude-sonnet-4,200,80,280,/, lines[2])
    assert_match(/^TOTAL,300,130,430,/, lines[3])
  end

  def test_cost_outputs_elapsed_times
    tracker = AIA::SessionTracker.new
    tracker.instance_variable_get(:@turns) << {
      model: 'gpt-4o-mini',
      input_tokens: 100,
      output_tokens: 50,
      tokens: 150,
      cost: 0.0,
      elapsed: 12.5,
      timestamp: Time.now
    }
    AIA.stubs(:session_tracker).returns(tracker)
    @test_config.stubs(:output).returns(OpenStruct.new(file: nil))

    @instance.cost
    output = @captured_output.string

    assert_match(/12\.5s/, output)
  end

  def test_cost_skips_model_switch_events
    tracker = AIA::SessionTracker.new
    tracker.instance_variable_get(:@turns) << {
      type: :model_switch,
      from: 'gpt-4o-mini',
      to: 'claude-sonnet-4',
      timestamp: Time.now
    }
    tracker.instance_variable_get(:@turns) << {
      model: 'claude-sonnet-4',
      input_tokens: 200,
      output_tokens: 80,
      tokens: 280,
      cost: 0.001,
      elapsed: 3.0,
      timestamp: Time.now
    }
    AIA.stubs(:session_tracker).returns(tracker)
    @test_config.stubs(:output).returns(OpenStruct.new(file: nil))

    @instance.cost
    lines = @captured_output.string.strip.split("\n")

    # Header + 1 data row + TOTAL = 3 lines (model_switch skipped)
    assert_equal 3, lines.size
    assert_match(/^claude-sonnet-4/, lines[1])
  end

  def test_cost_includes_similarity_column_when_present
    tracker = AIA::SessionTracker.new
    tracker.instance_variable_get(:@turns) << {
      model: 'claude-sonnet-4',
      input_tokens: 100,
      output_tokens: 50,
      tokens: 150,
      cost: 0.001,
      elapsed: 2.0,
      similarity: nil,
      timestamp: Time.now
    }
    tracker.instance_variable_get(:@turns) << {
      model: 'gpt-4o-mini',
      input_tokens: 200,
      output_tokens: 80,
      tokens: 280,
      cost: 0.0005,
      elapsed: 3.0,
      similarity: 0.856,
      timestamp: Time.now
    }
    AIA.stubs(:session_tracker).returns(tracker)
    @test_config.stubs(:output).returns(OpenStruct.new(file: nil))

    @instance.cost
    lines = @captured_output.string.strip.split("\n")

    assert_match(/similarity$/, lines[0], "Header should include similarity column")
    assert_match(/ref$/, lines[1], "Reference model should show 'ref'")
    assert_match(/85\.6%$/, lines[2], "Second model should show similarity percentage")
    assert_match(/,$/, lines[3], "TOTAL row should have empty similarity")
  end

  def test_cost_omits_similarity_column_when_not_present
    tracker = AIA::SessionTracker.new
    tracker.instance_variable_get(:@turns) << {
      model: 'gpt-4o-mini',
      input_tokens: 100,
      output_tokens: 50,
      tokens: 150,
      cost: 0.0,
      elapsed: 1.0,
      timestamp: Time.now
    }
    AIA.stubs(:session_tracker).returns(tracker)
    @test_config.stubs(:output).returns(OpenStruct.new(file: nil))

    @instance.cost
    lines = @captured_output.string.strip.split("\n")

    refute_match(/similarity/, lines[0], "Header should not include similarity for single-model")
  end

  # A row that was not the conversation (compaction, a special mode, a
  # probe) is labelled in a last purpose column; the others leave it empty.
  def test_cost_adds_a_purpose_column_when_a_row_has_one
    tracker = AIA::SessionTracker.new
    turns = tracker.instance_variable_get(:@turns)
    turns << { model: 'gpt-4o-mini', input_tokens: 100, output_tokens: 50, cost: 0.0, elapsed: 1.0 }
    turns << { model: 'gpt-4o-mini', input_tokens: 300, output_tokens: 90, cost: 0.0, elapsed: 2.0, purpose: 'compaction' }
    AIA.stubs(:session_tracker).returns(tracker)
    @test_config.stubs(:output).returns(OpenStruct.new(file: nil))

    @instance.cost
    lines = @captured_output.string.strip.split("\n")

    assert_equal 'model,input_tokens,output_tokens,total_tokens,cost,elapsed,purpose', lines[0]
    assert_equal 'gpt-4o-mini,100,50,150,$0.00000,1.0s,', lines[1]
    assert_equal 'gpt-4o-mini,300,90,390,$0.00000,2.0s,compaction', lines[2]
    assert_equal 'TOTAL,400,140,540,$0.00000,2.0s,', lines[3]
  end

  def test_cost_omits_the_purpose_column_when_no_row_has_one
    tracker = AIA::SessionTracker.new
    tracker.instance_variable_get(:@turns) << { model: 'gpt-4o-mini', input_tokens: 1, output_tokens: 1, purpose: nil }
    AIA.stubs(:session_tracker).returns(tracker)
    @test_config.stubs(:output).returns(OpenStruct.new(file: nil))

    @instance.cost

    refute_match(/purpose/, @captured_output.string)
  end
end
