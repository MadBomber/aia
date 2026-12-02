# frozen_string_literal: true

# test/aia/directives/compact_and_search_directives_test.rb
#
# /compact, /search and the /review context-use line, run against real
# RobotLab robots (and a real crew Network) standing in for AIA.client. No
# LLM call is made: the summarizer is a lambda.

require_relative '../../test_helper'
require_relative '../compaction_fixtures'

class CompactAndSearchDirectivesTest < Minitest::Test
  include CompactionFixtures

  def setup
    @original_stdout = $stdout
    $stdout = StringIO.new
    @directives = AIA::ContextDirectives.new
    @tobor = robot
    AIA.stubs(:client).returns(@tobor)
    AIA::CompactionSummarizer.stubs(:build).returns(->(_prompt) { 'condensed' })
    # A private hook registry, so hooks are not left on the global one.
    @hooks = RobotLab::HookRegistry.new
    RobotLab.stubs(:hooks).returns(@hooks)
    AIA::GuardMonitor.drain
    AIA::CompactionNotice.drain
  end

  def teardown
    $stdout = @original_stdout
    AIA::GuardMonitor.drain
    AIA::CompactionNotice.drain
    super
  end

  def say(text)
    @tobor.chat.add_message(role: :user, content: text)
  end

  # --- /compact ---------------------------------------------------------------

  def test_compact_saves_a_pre_compact_checkpoint_that_restore_undoes
    report = @directives.compact([])

    assert_includes report, 'Tobor: 13 → 11 messages'
    assert_equal ['pre-compact'], @directives.checkpoint_names
    assert_equal 13, @directives.checkpoint_store['pre-compact'][:position]

    assert_includes @directives.restore(['pre-compact']), "Context restored to checkpoint 'pre-compact'"
    assert_equal 13, @tobor.messages.size
    assert_includes @tobor.messages[1].content, 'sourdough'
  end

  def test_a_second_compact_replaces_the_pre_compact_checkpoint
    @directives.compact([])
    @directives.checkpoint(['mine'])
    8.times { say("ruby hashes question number #{it} about default values") }

    @directives.compact(['--summary'])

    assert_equal %w[mine pre-compact], @directives.checkpoint_names
    assert_equal 19, @directives.checkpoint_store['pre-compact'][:position]
  end

  def test_compact_with_nothing_to_do_takes_no_checkpoint
    AIA.stubs(:client).returns(robot(turns: CONVERSATION.first(2)))

    assert_match(/\ANothing to compact/, @directives.compact([]))
    assert_empty @directives.checkpoint_names
  end

  def test_compact_without_a_session
    AIA.stubs(:client).returns(nil)

    assert_equal 'Error: No active chat sessions found.', @directives.compact([])
  end

  def test_compact_reaches_every_crew_member
    spark = robot('Spark')
    crew  = AIA::RobotFactory.build_crew(@tobor)
    crew.add_robot(spark)
    AIA.stubs(:client).returns(crew)

    report = @directives.compact([])

    assert_equal([11, 11], [@tobor, spark].map { it.messages.size })
    assert_includes report, 'Spark: 13 → 11 messages'
  end

  # The summarizer is a real robot whose budget runs out on the summary it
  # writes: the paid-for summary is used, /compact notes the spent budget in
  # one line, and no guard notice (meant for crew robots) follows it.
  def test_a_summarizer_overrun_keeps_the_summary_and_is_reported_once
    config = AIA::Config.new
    config.models = AIA::Config::TO_MODEL_SPECS.call(['gpt-4o-mini'])
    config.robot.token_budget = 10
    AIA.stubs(:config).returns(config)
    AIA::CompactionSummarizer.unstub(:build) # setup stubs it with a lambda
    summarizer = AIA::CompactionSummarizer.build(config)
    # As ask does, the answer lands in the chat, where robot_lab counts its tokens.
    summarizer.instance_variable_get(:@robot).define_singleton_method(:ask) do |*, **|
      chat.add_message(RubyLLM::Message.new(role: :assistant, content: 'short', input_tokens: 20, output_tokens: 5))
    end
    AIA::CompactionSummarizer.stubs(:build).returns(summarizer)
    AIA::GuardMonitor.install!

    report = @directives.compact(['--summary'])

    assert_includes report, 'Tobor: 13 → 3 messages'
    assert_includes report, "The summarizer's budget is now spent (Token budget reached: 25 tokens used of 10)"
    assert_equal %i[system user assistant], @tobor.messages.map(&:role)
    assert_empty AIA::GuardMonitor.drain
    assert_empty AIA::CompactionNotice.drain
  end

  # In the chat loop, a /compact shows its own report and nothing else: it
  # does not run robot_lab's compaction hooks, so no auto-compaction notice
  # follows, and no robot guard stopped anything.
  def test_compact_in_the_chat_loop_shows_only_its_report
    config = AIA::Config.new
    config.models = AIA::Config::TO_MODEL_SPECS.call(['gpt-4o-mini'])
    AIA.stubs(:config).returns(config)
    AIA::Directive.register_all
    AIA::GuardMonitor.drain
    AIA::CompactionNotice.drain
    ui = stub_everything('ui_presenter')
    ui.expects(:display_info).never # anything but the report below
    ui.expects(:display_info).with(regexp_matches(/\ACompacted the conversation by relevance\./)).once
    chat_loop = AIA::ChatLoop.new(@tobor, ui, AIA::DirectiveProcessor.new)

    chat_loop.send(:process_input, '/compact')

    assert_equal 11, @tobor.messages.size
  end

  def test_checkpoint_refuses_the_reserved_name
    result = @directives.checkpoint(['pre-compact'])

    assert_equal "Error: 'pre-compact' is reserved for the checkpoint /compact saves; choose another name.", result
    assert_empty @directives.checkpoint_names
  end

  # After /compact the checkpoints saved before it no longer mark a point in
  # the conversation: /review names them in one line instead of placing
  # markers at stale positions. A checkpoint saved afterwards is marked.
  def test_review_marks_only_checkpoints_in_the_current_conversation
    @directives.checkpoint(['early'])
    @directives.compact([])
    @directives.checkpoint(['after'])
    $stdout = StringIO.new

    @directives.review([])

    output = $stdout.string
    assert_includes output, 'Not in this conversation (saved before it was compacted or restored): early, pre-compact'
    assert_includes output, '📍 [Checkpoint: after]'
    refute_includes output, '📍 [Checkpoint: early'
  end

  # A bare /restore goes to the checkpoint before the most recent one the
  # user saved; the automatic pre-compact checkpoint does not shift it.
  def test_bare_restore_ignores_the_pre_compact_checkpoint
    @directives.checkpoint(['one'])
    say('ruby hashes and frozen string keys')
    @directives.checkpoint(['two'])
    @directives.compact([])

    result = @directives.restore([])

    assert_includes result, "Context restored to checkpoint 'one' (position 13)."
    assert_includes result, 'Removed 2 checkpoint(s) saved after it.'
    assert_equal ['one'], @directives.checkpoint_names
  end

  # After /compact the conversation is shorter, so a checkpoint saved then has
  # a lower position than the ones before it. Order of saving still decides.
  def test_bare_restore_after_compacting_goes_by_save_order
    @directives.checkpoint(['one'])
    @directives.compact([])
    @directives.checkpoint(['two'])
    say('ruby hashes and frozen string keys')
    @directives.checkpoint(['three'])

    assert_includes @directives.restore([]), "Context restored to checkpoint 'two' (position 11)."
    assert_equal %w[one pre-compact two], @directives.checkpoint_names
  end

  # --- /search ----------------------------------------------------------------

  def test_search_lists_hits_from_the_chief
    report = @directives.search(%w[sourdough starter])

    assert_match(/\AMessages in Tobor's conversation matching "sourdough starter"/, report)
    assert_includes report, '#2 [User]'
  end

  def test_search_without_a_session
    AIA.stubs(:client).returns(nil)

    assert_equal 'Error: No active chat sessions found.', @directives.search(['x'])
  end

  def test_find_is_an_alias
    assert_equal @directives.method(:search).original_name, @directives.method(:find).original_name
  end

  def test_compact_and_search_are_shown_not_sent
    processor = AIA::DirectiveProcessor.new

    %w[/compact /search /find].each { assert processor.state_setting?("#{it} words"), it }
  end

  # --- /review ----------------------------------------------------------------

  def test_review_shows_context_use_against_the_configured_window
    config = AIA::Config.new
    config.robot.context_window = 1_000
    AIA.stubs(:config).returns(config)
    tokens = AIA::ContextUsage.estimated_tokens(@tobor.messages)

    @directives.review([])

    assert_includes $stdout.string, "Context use: ~#{tokens} tokens (#{(tokens / 10.0).round}% of a 1,000-token window)"
  end
end
