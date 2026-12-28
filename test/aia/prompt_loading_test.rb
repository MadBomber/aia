require_relative '../test_helper'
require 'ostruct'
require 'tmpdir'
require 'fileutils'
require_relative '../../lib/aia'

# Prompt lookup and rendering: IDs with hyphens, folders and paths, piped
# text, front-matter pipelines, and parameters declared by included files.
class PromptLoadingTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir('aia_prompts')
    @config = OpenStruct.new(
      models: [], pipeline: [], context_files: [], executable_prompt_content: nil,
      llm: OpenStruct.new(temperature: 0.7),
      flags: OpenStruct.new(chat: false, fuzzy: false, erb: true, shell: false),
      tools: OpenStruct.new(paths: []),
      prompts: OpenStruct.new(dir: @dir, extname: '.md', roles_prefix: 'roles', role: nil)
    )
    AIA.stubs(:config).returns(@config)
    @handler = AIA::PromptHandler.new
  end

  def teardown
    FileUtils.remove_entry(@dir)
    PM.configure do |c|
      c.shell = true
      c.erb   = true
    end
  end

  def write_prompt(id, text)
    path = File.join(@dir, "#{id}.md")
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
    path
  end

  def test_hyphenated_prompt_id_loads_the_file
    write_prompt('code-review', 'Review the code.')
    assert_equal 'Review the code.', @handler.fetch_prompt('code-review').to_s
  end

  def test_folder_prompt_id_loads_the_file
    write_prompt('dev/review', 'Dev review.')
    assert_equal 'Dev review.', @handler.fetch_prompt('dev/review').to_s
  end

  def test_path_based_prompt_id_loads_the_file
    path = write_prompt('elsewhere', 'From a path.')
    assert_equal 'From a path.', @handler.fetch_prompt(path.delete_suffix('.md')).to_s
  end

  # Bug #21: parameters named after private Kernel methods (needs prompt_manager 1.2)
  def test_parameters_named_after_kernel_methods_render_their_values
    write_prompt('report', "---\nparameters:\n  format: markdown\n  test: unit\n---\nAs <%= format %> for <%= test %>.")

    assert_equal 'As markdown for unit.', @handler.fetch_prompt('report').to_s.strip
  end

  def test_piped_single_word_is_text_not_a_file
    @config.executable_prompt_content = 'hello'
    assert_equal 'hello', @handler.fetch_prompt('__EXECUTABLE_PROMPT__').to_s
  end

  def test_piped_text_ending_in_md_is_text_not_a_file
    @config.executable_prompt_content = 'summarize notes.md'
    assert_equal 'summarize notes.md', @handler.fetch_prompt('__EXECUTABLE_PROMPT__').to_s
  end

  def test_front_matter_pipeline_string_is_split_on_commas
    write_prompt('first', "---\npipeline: second, third\n---\nGo.")
    @handler.fetch_prompt('first')
    assert_equal %w[second third], @config.pipeline
  end

  def test_front_matter_config_pipeline_string_is_split_on_commas
    write_prompt('first', "---\nconfig:\n  pipeline: second,third\n---\nGo.")
    @handler.fetch_prompt('first')
    assert_equal %w[second third], @config.pipeline
  end

  {
    'bad_yaml'    => ["---\ntemperature: [0.2\n---\nGo.", Psych::SyntaxError],
    'bad_header'  => ["---\n- a\n---\nGo.", PM::MetadataError],
    'bad_shell'   => ["---\nshell: true\n---\nToday is $(exit 3)", PM::ShellCommandError],
    'bad_include' => ['<%= include "nope.md" %>', Errno::ENOENT],
    'bad_erb'     => ['<% if x %>', SyntaxError],
    'bad_math'    => ['<%= 1/0 %>', ZeroDivisionError]
  }.each do |id, (source, cause)|
    define_method("test_pipeline_reports_#{id}_on_one_line") do
      error = assert_raises(AIA::PromptError) { run_prompt(id, source) }

      assert_instance_of cause, error.cause
      assert_equal 1, error.message.lines.size
      assert_includes error.message, "prompt '#{id}'"
      assert_includes error.message, error.cause.message.lines.first.strip
    end
  end

  def test_pipeline_names_the_prompt_with_an_invalid_model
    error = assert_raises(AIA::ConfigurationError) do
      run_prompt('bad_model', "---\nconfig:\n  models: 42\n---\nGo.")
    end

    assert_includes error.message, "prompt 'bad_model'"
    assert_includes error.message, "'models'"
    assert_includes error.message, "Integer"
  end

  def test_debug_keeps_the_original_render_error
    assert_raises(ZeroDivisionError) { run_prompt('bad_math', '<%= 1/0 %>', debug: true) }
  end

  def test_pipeline_list
    assert_equal %w[a b], AIA::PromptHandler.pipeline_list('a, b')
    assert_equal %w[a b c], AIA::PromptHandler.pipeline_list(['a', 'b,c'])
    assert_equal %w[a], AIA::PromptHandler.pipeline_list('a')
    assert_empty AIA::PromptHandler.pipeline_list(nil)
  end

  def test_prompt_file_path
    assert_equal '/p/a/b.md', AIA::SkillUtils.prompt_file_path('a/b', dir: '/p', extname: '.md')
    assert_equal File.expand_path('~/x.md'), AIA::SkillUtils.prompt_file_path('~/x', dir: '/p', extname: '.md')
    assert_equal '/abs/y.txt', AIA::SkillUtils.prompt_file_path('/abs/y.txt', dir: '/p', extname: '.md')
  end

  private

  def run_prompt(id, source, debug: false)
    write_prompt(id, source)
    @config.pipeline = [id]
    AIA.stubs(:debug?).returns(debug)
    AIA::LLMErrorCollector.stubs(:install!)
    AIA::PipelineOrchestrator.new(
      robot: nil, prompt_handler: @handler, input_collector: nil,
      ui_presenter: nil, session_tracker: nil
    ).process(@config)
  end
end

class IncludedParameterTest < Minitest::Test
  # Other tests leave PM's global erb setting off.
  def setup
    PM.configure { it.erb = true }
  end

  def test_parameter_declared_only_in_included_file_is_asked_for
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, 'child.md'), "---\nparameters:\n  name: null\n---\nHi <%= name %>.")
      parent = File.join(dir, 'parent.md')
      File.write(parent, "Start. <%= include 'child.md' %>")

      collector = mock('input_collector')
      collector.expects(:collect).with({ 'name' => nil }).returns({ 'name' => 'Pat' })
      orchestrator = AIA::PipelineOrchestrator.new(
        robot: nil, prompt_handler: nil, input_collector: collector,
        ui_presenter: nil, session_tracker: nil
      )

      text = orchestrator.send(:render_prompt, PM.parse(Pathname.new(parent)))
      assert_equal 'Start. Hi Pat.', text
    end
  end

  def test_unanswered_parameter_still_raises
    parsed = PM.parse_string("---\nparameters:\n  name: null\n---\n<%= name %>")
    collector = mock('input_collector')
    collector.expects(:collect).once.returns({ 'name' => nil })
    orchestrator = AIA::PipelineOrchestrator.new(
      robot: nil, prompt_handler: nil, input_collector: collector,
      ui_presenter: nil, session_tracker: nil
    )

    assert_raises(PM::MissingParameterError) { orchestrator.send(:render_prompt, parsed) }
  end

  def test_missing_parameter_names
    assert_equal %w[a b], AIA::PipelineOrchestrator.missing_parameter_names('Missing required parameters: a, b')
  end
end
