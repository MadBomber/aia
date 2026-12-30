# frozen_string_literal: true

require_relative '../test_helper'
require_relative '../../examples/plugins/cli_help_analyzer_tool'
require 'tmpdir'

class CliHelpAnalyzerToolTest < Minitest::Test
  def test_generated_plugin_loads_and_preserves_argument_requirements
    help = <<~HELP
      Usage: example_cli <path> [format]
      --count COUNT  Number of rows to show ("0" means none)
    HELP
    Open3.expects(:capture3).with('example_cli', '--help').returns([help, '', stub(success?: true)])

    Dir.mktmpdir do |dir|
      result = CliHelpAnalyzerTool.new.execute(command: 'example_cli', generate_plugin: true, plugins_dir: dir)

      assert result[:success], result[:error]
      load result.fetch(:generated_plugin)
      assert_equal 'ExampleCliTool', result[:suggested_class_name]
      assert_equal 'example_cli_tool', ExampleCliTool.name

      tool = ExampleCliTool.new
      assert_equal [[:keyreq, :path], [:key, :format], [:key, :count]], tool.method(:execute).parameters

      schema = tool.parameters_schema
      assert_equal ['path'], schema.fetch('required')
      count = schema.fetch('properties').fetch('count')
      assert_equal 'integer', count.fetch('type')
      assert_equal 'Number of rows to show ("0" means none)', count.fetch('description')
    end
  ensure
    Object.send(:remove_const, :ExampleCliTool) if defined?(ExampleCliTool)
  end
end
