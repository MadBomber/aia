# frozen_string_literal: true

# test/aia/compaction_notice_test.rb
#
# The notice shown when robot.auto_compact compacted a conversation. Real
# RobotLab robots run with their LLM call (#ask) replaced, so robot_lab's own
# compaction step and hooks fire but no request is made.

require_relative '../test_helper'
require_relative '../../lib/aia'

class CompactionNoticeTest < Minitest::Test
  Msg = Struct.new(:content)

  def setup
    AIA::CompactionNotice.drain
    # A private hook registry, so the hook is not left on the global one.
    @hooks = RobotLab::HookRegistry.new
    RobotLab.stubs(:hooks).returns(@hooks)
    AIA::CompactionNotice.install!
  end

  def teardown
    AIA::CompactionNotice.drain
  end

  # A real robot with +turns+ earlier messages and an auto_compact strategy.
  def robot(strategy, turns: 6)
    bot = RobotLab.build(name: 'Tobor', model: 'gpt-4o-mini', system_prompt: 'Be brief.',
                         config: RobotLab::RunConfig.new(auto_compact: strategy))
    turns.times { bot.chat.add_message(role: it.even? ? :user : :assistant, content: "turn #{it} " * 20) }
    bot.define_singleton_method(:ask) do |*, **|
      RubyLLM::Message.new(role: :assistant, content: 'hi', input_tokens: 5, output_tokens: 1)
    end
    bot
  end

  def test_install_registers_once
    registry = RobotLab::HookRegistry.new

    2.times { AIA::CompactionNotice.install!(registry) }

    assert_equal(1, registry.registrations.count { it.handler_class == AIA::CompactionNotice })
  end

  def test_auto_compaction_that_drops_messages_queues_a_notice
    keep_last_two = ->(bot) { bot.replace_messages(bot.messages.first(1) + bot.messages.last(2)) }

    robot(keep_last_two).run('next')

    notices = AIA::CompactionNotice.drain
    assert_equal 1, notices.size
    assert_match(/\ATobor: conversation compacted automatically to fit the context window \(7 → 3 messages, ~\d+ → ~\d+ tokens\)\./,
                 notices.first)
    assert_empty AIA::CompactionNotice.drain
  end

  def test_a_strategy_that_changes_nothing_queues_nothing
    robot(->(_bot) { false }).run('next')

    assert_empty AIA::CompactionNotice.drain
  end

  # Counts after_compaction calls on one robot.
  class Fired < RobotLab::Hook
    class << self
      attr_accessor :count

      def after_compaction(_ctx)
        self.count += 1
      end
    end
  end

  # With robot.context_window set, auto_compact is AutoCompactor's Proc and
  # robot_lab runs the compaction hooks on every turn; below the threshold
  # nothing is compressed and nothing is said.
  def test_context_window_proc_fires_every_turn_but_speaks_only_on_a_drop
    Fired.count = 0
    bot = robot(AIA::AutoCompactor.for_window(1_000_000, 0.8))
    bot.on(Fired)

    3.times { bot.run("turn #{it}") }

    assert_equal 3, Fired.count
    assert_empty AIA::CompactionNotice.drain
  end

  def test_notice_is_nil_without_a_result_or_a_change
    before = [Msg.new('a'), Msg.new('b')]

    assert_nil AIA::CompactionNotice.notice(nil, before, nil)
    assert_nil AIA::CompactionNotice.notice(nil, before, before.dup)
    assert_nil AIA::CompactionNotice.notice(nil, before.first(1), before)
    assert_match(/\AA robot: conversation compacted/, AIA::CompactionNotice.notice(nil, before, before.first(1)))
  end
end

class CompactionNoticeDisplayTest < Minitest::Test
  Msg     = Struct.new(:content)
  Context = Struct.new(:robot, :messages_before, :compacted_messages)

  def setup
    AIA::CompactionNotice.drain
  end

  def teardown
    AIA::CompactionNotice.drain
  end

  def compacted!
    robot = Struct.new(:name).new('Tobor')
    AIA::CompactionNotice.after_compaction(Context.new(robot, [Msg.new('a'), Msg.new('b')], [Msg.new('a')]))
  end

  def test_chat_loop_shows_the_notice_after_the_turn
    ui = stub_everything('ui_presenter')
    AIA.stubs(:config).returns(OpenStruct.new(flags: OpenStruct.new(tokens: false), tool_filter: nil))
    chat_loop = AIA::ChatLoop.new(nil, ui, nil)
    compacted!
    ui.expects(:display_info).with(regexp_matches(/\ATobor: conversation compacted automatically/)).once

    chat_loop.send(:report_guard_notices)
  end

  # A one-shot answer goes to stdout; the notice goes to stderr.
  def test_one_shot_pipeline_reports_the_notice_on_stderr
    config = OpenStruct.new(flags: OpenStruct.new(track_pipeline: false), pipeline: ['p'])
    orchestrator = AIA::PipelineOrchestrator.new(robot: nil, prompt_handler: nil, input_collector: nil,
                                                 ui_presenter: AIA::UIPresenter.new, session_tracker: nil)
    test = self
    orchestrator.define_singleton_method(:run_step) { |*| test.compacted! }

    out, err = capture_io { orchestrator.process(config) }

    assert_empty out
    assert_match(/Tobor: conversation compacted automatically to fit the context window \(2 → 1 messages/, err)
    assert_empty AIA::CompactionNotice.drain
  end
end
