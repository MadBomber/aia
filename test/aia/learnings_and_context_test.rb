# frozen_string_literal: true

# test/aia/learnings_and_context_test.rb
#
# Learnings meet the conversation tools: the /compact summarizer, checkpoints
# and /review across a /forget rebuild, /compact, /search, and /model's
# replay. robot_lab stores each user message with the learnings block in
# front of it (see LearningsBlockTest); these tests put such messages in a
# real crew's conversation (RobotLab robots, no LLM call) and check that the
# block is neither shown nor summarized, and that the current learnings still
# reach the next message.

require_relative '../test_helper'
require 'tmpdir'
require_relative '../../lib/aia'

class LearningsAndContextTest < Minitest::Test
  BLOCK = "LEARNINGS FROM PREVIOUS RUNS:\n- Answer in metric units.\n- Mention the sourdough starter.\n\n"

  TURNS = [
    [:user, "#{BLOCK}How do ruby hashes handle default values for missing keys"],
    [:assistant, 'Ruby hashes return the default value or call the default proc for a missing key.'],
    [:user, "#{BLOCK}What about ruby hashes and comparing keys by identity"],
    [:assistant, 'compare_by_identity makes a ruby hash compare keys with equal? instead of eql?.']
  ].freeze

  def setup
    @dir = Dir.mktmpdir('learnings_context')
    @config = AIA::Config.new
    @config.models = AIA::Config::TO_MODEL_SPECS.call(['gpt-4o-mini'])
    @config.flags.no_mcp = true
    @config.loaded_tools = []
    @config.paths.aia_dir = @dir
    @config.learnings.enabled = true
    AIA.stubs(:config).returns(@config)
    AIA.stubs(:mcp_manager).returns(nil)
    AIA::ToolLoader.stubs(:filtered_tools).returns([])
    AIA::ToolLoader.stubs(:cached_tools).returns([])
    RobotLab.stubs(:hooks).returns(RobotLab::HookRegistry.new)
    AIA::Learnings.reset!
    AIA::LearningRecorder.drain
    @original_stdout = $stdout
    $stdout = StringIO.new
    @context = AIA::ContextDirectives.new
  end

  def teardown
    $stdout = @original_stdout
    AIA::Learnings.reset!
    AIA::LearningRecorder.drain
    AIA.client = nil
    FileUtils.rm_rf(@dir)
  end

  # A crew whose chief holds the two learnings and TURNS.
  def start
    store_dir = File.join(@dir, 'learnings')
    FileUtils.mkdir_p(store_dir)
    File.write(File.join(store_dir, 'global.md'), "- Answer in metric units.\n- Mention the sourdough starter.\n")
    AIA::Learnings.start(@config, writable: true, notify: ->(_line) {})
    AIA.client = AIA::RobotFactory.build(@config)
    TURNS.each { |role, content| chief.chat.add_message(role: role, content: content) }
  end

  def chief = AIA.client.chief

  def say(text)
    chief.chat.add_message(role: :user, content: "#{BLOCK}#{text}")
    chief.chat.add_message(role: :assistant, content: "Answer about #{text}")
  end

  def forget(number) = AIA::LearningDirectives.new.forget([number.to_s])

  def review
    $stdout.truncate(0)
    $stdout.rewind
    @context.review([])
    $stdout.string
  end

  # The message +robot+'s LLM call receives, captured instead of sent.
  def sent_message(robot, prompt)
    sent = nil
    robot.define_singleton_method(:ask) do |message = nil, *, **|
      sent = message
      RubyLLM::Message.new(role: :assistant, content: 'ok', input_tokens: 1, output_tokens: 1, model: 'gpt-4o-mini')
    end
    robot.run(prompt, mcp: :none, tools: :none)
    sent
  end

  # --- the /compact summarizer -------------------------------------------------

  def test_the_compaction_summarizer_gets_no_learnings
    start
    summarizer = AIA::CompactionSummarizer.build(@config, tracker: nil)
    robot = summarizer.instance_variable_get(:@robot)

    assert_empty robot.learnings
    assert_equal 'Summarize this.', sent_message(robot, 'Summarize this.')
  end

  def test_learn_at_crew_does_not_reach_the_summarizer
    start
    AIA::LearningDirectives.new.learn(%w[@crew Prefer short answers.])
    robot = AIA::CompactionSummarizer.build(@config, tracker: nil).instance_variable_get(:@robot)

    assert_empty robot.learnings
  end

  # --- checkpoints and /review across a /forget rebuild ------------------------

  def test_checkpoints_restore_after_a_forget_rebuild
    start
    @context.checkpoint(['early'])
    say('fetch with missing keys raising KeyError')
    @context.checkpoint(['late'])
    old_chief = chief

    forget(2)

    refute_same old_chief, chief
    assert_equal 'Answer in metric units.', chief.learnings.join
    assert_equal %w[early late], @context.checkpoint_names
    sequences = @context.checkpoint_names.map { @context.checkpoint_store[it][:sequence] }

    assert_equal [1, 2], sequences

    assert_includes @context.restore(['early']), "Context restored to checkpoint 'early' (position 5)"
    assert_equal 5, chief.messages.size
    assert_equal 'How do ruby hashes handle default values for missing keys', chief.messages[1].content
  end

  def test_review_markers_still_line_up_after_a_forget_rebuild
    start
    @context.checkpoint(['early'])
    say('fetch with missing keys raising KeyError')
    forget(2)

    output = review

    assert_includes output, '📍 [Checkpoint: early]'
    refute_includes output, 'LEARNINGS FROM PREVIOUS RUNS'
    assert_includes output, '[User]: How do ruby hashes handle default values for missing keys'
  end

  def test_forget_takes_the_old_blocks_out_of_the_conversation
    start
    forget(2)

    users = chief.messages.select { it.role == :user }.map(&:content)

    assert_equal ['How do ruby hashes handle default values for missing keys',
                  'What about ruby hashes and comparing keys by identity'], users
    assert_equal "LEARNINGS FROM PREVIOUS RUNS:\n- Answer in metric units.\n\nNext?", sent_message(chief, 'Next?')
  end

  def test_pre_compact_restores_after_a_forget_rebuild
    start
    say('fetch with missing keys raising KeyError')
    AIA::CompactionSummarizer.stubs(:build).returns(->(_prompt) { 'condensed' })
    @context.compact(['--summary'])
    forget(1)

    assert_includes @context.restore(['pre-compact']), "Context restored to checkpoint 'pre-compact' (position 7)"
    assert_equal 7, chief.messages.size
    refute(chief.messages.any? { it.content.to_s.include?('LEARNINGS FROM PREVIOUS RUNS') })
  end

  # --- /compact and /search -----------------------------------------------------

  def test_the_summary_prompt_leaves_the_block_out_and_learnings_come_next_turn
    start
    prompts = []
    AIA::CompactionSummarizer.stubs(:build).returns(->(prompt) { prompts << prompt and 'They talked about hashes.' })

    @context.compact(['--summary'])

    refute_includes prompts.join, 'LEARNINGS FROM PREVIOUS RUNS'
    assert_includes prompts.join, 'user: How do ruby hashes handle default values'
    assert_equal 2, chief.learnings.size
    assert sent_message(chief, 'Next?').start_with?(BLOCK)
  end

  def test_compact_condense_prompts_leave_the_block_out
    start
    6.times { say("ruby hashes question number #{it} about default values") }
    prompts = []
    AIA::CompactionSummarizer.stubs(:build).returns(->(prompt) { prompts << prompt and 'condensed' })

    @context.compact(['sourdough'])

    refute_empty prompts
    refute_includes prompts.join, 'LEARNINGS FROM PREVIOUS RUNS'
    assert sent_message(chief, 'Next?').start_with?(BLOCK)
  end

  def test_search_excerpts_leave_the_block_out
    start

    report = @context.search(%w[identity])

    assert_includes report, '[User]'
    assert_includes report, 'What about ruby hashes and comparing keys by identity'
    refute_includes report, 'LEARNINGS'
  end

  # --- /model -------------------------------------------------------------------

  def test_model_replay_sends_each_turn_without_the_old_block
    start
    new_chief = AIA::RobotFactory.build(@config).chief
    sent = []
    new_chief.define_singleton_method(:ask) do |message = nil, *, **|
      sent << message
      RubyLLM::Message.new(role: :assistant, content: 'ok', input_tokens: 1, output_tokens: 1, model: 'gpt-4o-mini')
    end

    AIA::HistoryTransfer.replay_history(chief, new_chief)

    assert_equal 2, sent.size
    assert(sent.all? { it.start_with?(BLOCK) && it.scan('LEARNINGS FROM PREVIOUS RUNS').one? })
  end
end
