# frozen_string_literal: true

# test/aia/turn_accounting_test.rb
#
# What the session tracker shows for a plain chief turn and for a
# multi-model turn: the turn counter, the token and cost totals, and the
# /cost CSV. Real RobotLab robots run, with their LLM call (#ask) replaced,
# so no request is made. The first tests pinned these numbers before turn
# recording moved onto a robot_lab hook (TurnRecorder) and still hold with
# it installed; the rest cover the runs only the hook sees.
#
# The hooks are installed on a registry of this test's own (RobotLab.hooks
# is stubbed), so they never leak into other tests.

require_relative '../test_helper'
require_relative '../../lib/aia'
require_relative '../../lib/aia/debate_handler'
require 'ostruct'

class TurnAccountingTest < Minitest::Test
  # Presents a turn the way ChatLoop and SpecialModeHandler do.
  class Presenter
    include AIA::ContentExtractor
  end

  def setup
    @hooks = RobotLab::HookRegistry.new
    RobotLab.stubs(:hooks).returns(@hooks)
    AIA::GuardMonitor.install!
    AIA::TurnRecorder.install!
    AIA::GuardMonitor.drain
    @tracker = AIA::SessionTracker.new
    AIA.stubs(:session_tracker).returns(@tracker)
    @config = OpenStruct.new(models: [OpenStruct.new(name: 'gpt-4o-mini')],
                             output: OpenStruct.new(file: nil), flags: OpenStruct.new(tokens: false))
    AIA.stubs(:config).returns(@config)
    @ui = stub_everything('ui_presenter')
    TTY::Spinner.stubs(:new).returns(stub_everything('spinner'))
  end

  def teardown
    AIA::GuardMonitor.drain
    super
  end

  # A real robot whose LLM call answers +reply+ with the given token counts.
  def robot(name, model, input, output, reply, **guards)
    RobotLab.build(name: name, model: model, system_prompt: 'Be brief.', **guards).tap do |bot|
      bot.define_singleton_method(:ask) do |prompt = nil, *, **|
        chat.add_message(role: :user, content: prompt.to_s)
        RubyLLM::Message.new(role: :assistant, content: reply, input_tokens: input, output_tokens: output,
                             model: model).tap { chat.add_message(it) }
      end
    end
  end

  def present(result, prompt, elapsed = nil)
    Presenter.new.present_result(result, prompt: prompt, elapsed: elapsed, ui_presenter: @ui, tracker: @tracker)
  end

  # The /cost CSV rows, without the elapsed column (wall-clock time varies).
  def cost_rows
    out, = capture_io { AIA::ConfigurationDirectives.new.cost }
    out.strip.split("\n").map { it.split(',').values_at(0..4).join(',') }
  end

  def plain_turn
    chief = robot('Tobor', 'gpt-4o-mini', 1000, 500, 'Ruby is a programming language.')
    result, _streamed, elapsed = AIA::StreamingRunner.new.run(chief, 'What is Ruby?')
    present(result, 'What is Ruby?', elapsed)
  end

  def multi_model_turn
    a = robot('Lyric', 'gpt-4o', 2000, 400, 'Ruby is a dynamic language focused on simplicity.')
    b = robot('Spark', 'gpt-4o-mini', 3000, 600, 'Ruby is a dynamic language that focuses on simplicity.')
    network = RobotLab.create_network(name: 'aia-parallel') do
      task :lyric, a, depends_on: :none
      task :spark, b, depends_on: :none
    end
    present(network.run(message: 'What is Ruby?'), 'What is Ruby?', 1.0)
  end

  def test_a_plain_chief_turn
    plain_turn

    assert_equal 1, @tracker.turn_count
    assert_equal 1500, @tracker.total_tokens
    assert_in_delta 0.00045, @tracker.total_cost, 1e-9
    assert_equal ['model,input_tokens,output_tokens,total_tokens,cost',
                  'gpt-4o-mini,1000,500,1500,$0.00045',
                  'TOTAL,1000,500,1500,$0.00045'], cost_rows
  end

  def test_a_multi_model_turn
    multi_model_turn

    assert_equal 1, @tracker.turn_count
    assert_equal 6000, @tracker.total_tokens
    assert_in_delta 0.00981, @tracker.total_cost, 1e-9
    assert_equal ['model,input_tokens,output_tokens,total_tokens,cost',
                  'gpt-4o,2000,400,2400,$0.00900',
                  'gpt-4o-mini,3000,600,3600,$0.00081',
                  'TOTAL,5000,1000,6000,$0.00981'], cost_rows
    assert_nil @tracker.turns[0][:similarity]
    assert_operator @tracker.turns[1][:similarity], :>, 0.5
  end

  def test_turns_add_up
    plain_turn
    multi_model_turn

    assert_equal 2, @tracker.turn_count
    assert_equal 7500, @tracker.total_tokens
    assert_equal 3, @tracker.turns.size
  end
  # --- runs only the hook sees ------------------------------------------------

  # A recruit the chief asks through a tool, a probe, a /model replay: no
  # call site records them. They cost, but are not turns.
  def test_a_run_no_call_site_records_is_counted_but_is_not_a_turn
    robot('Scout', 'gpt-4o-mini', 1000, 500, 'Found it.').run('look')

    assert_equal 0, @tracker.turn_count
    assert_equal 1500, @tracker.total_tokens
    assert_equal ['model,input_tokens,output_tokens,total_tokens,cost',
                  'gpt-4o-mini,1000,500,1500,$0.00045',
                  'TOTAL,1000,500,1500,$0.00045'], cost_rows
    assert_equal 'Scout', @tracker.turns.first[:robot]
  end

  def test_a_chief_turn_with_a_recruit_counts_both_runs_and_one_turn
    recruit = robot('Scout', 'gpt-4o', 2000, 400, 'Found it.')
    chief = robot('Tobor', 'gpt-4o-mini', 1000, 500, 'Ruby is a programming language.')
    chief.define_singleton_method(:ask) do |prompt = nil, *, **|
      recruit.run('help') # as a recruit tool would, mid-turn
      chat.add_message(role: :user, content: prompt.to_s)
      RubyLLM::Message.new(role: :assistant, content: 'Done.', input_tokens: 1000, output_tokens: 500,
                           model: 'gpt-4o-mini').tap { chat.add_message(it) }
    end
    result, _streamed, elapsed = AIA::StreamingRunner.new.run(chief, 'Go')
    present(result, 'Go', elapsed)

    assert_equal 1, @tracker.turn_count
    assert_equal 3900, @tracker.total_tokens
    assert_equal(%w[gpt-4o gpt-4o-mini], @tracker.turns.map { it[:model] })
  end

  # The answer of the call that crossed the budget is recorded by on_error
  # and again by the chat turn that presents it: counted once.
  def test_an_answer_that_crossed_the_budget_is_counted_once
    chief = robot('Tobor', 'gpt-4o-mini', 20, 5, 'The answer.', token_budget: 10)
    result, _streamed, elapsed = AIA::StreamingRunner.new.run(chief, 'Go')
    present(result, 'Go', elapsed)

    assert_equal 1, @tracker.turn_count
    assert_equal 25, @tracker.total_tokens
    assert_equal 1, @tracker.turns.size
  end

  # /compact's summary requests cost money but are not chat turns: they are
  # counted once, labelled 'compaction', and leave the turn counter alone.
  def test_a_compact_summary_is_counted_once_and_is_not_a_turn
    summarizer = AIA::CompactionSummarizer.new(robot(AIA::CompactionSummarizer::NAME, 'gpt-4o-mini', 1000, 500, 'Summary.'))
    summarizer.call('Summarize this.')

    assert_equal 0, @tracker.turn_count
    assert_equal 1500, @tracker.total_tokens
    assert_equal(['compaction'], @tracker.turns.map { it[:purpose] })
  end

  # Before, a debate was one turn with no tokens: its robots' runs were
  # never recorded.
  def test_a_debate_counts_every_robots_runs_as_one_turn
    ace = robot('Ace', 'gpt-4o-mini', 100, 50, 'Postgres, for its transactions and mature tooling.')
    bo  = robot('Bo', 'gpt-4o-mini', 100, 50, 'Postgres, for its transactions and mature tooling.')
    crew = RobotLab.create_network(name: 'aia-crew') do
      task :ace, ace, depends_on: :none
      task :bo, bo, depends_on: :none
    end
    AIA::DebateHandler.new(robot: crew, ui_presenter: @ui, tracker: @tracker)
                      .handle(AIA::HandlerContext.new(prompt: 'Which database?'))

    assert_equal 1, @tracker.turn_count
    assert_equal 4 * 150, @tracker.total_tokens # two rounds, two robots
  end

  # /forget (LearningRefresh) and /model rebuild the crew; the hooks are on
  # robot_lab's registry, not on the robots, so the rebuilt chief is counted
  # like the old one and nothing is installed a second time.
  def test_a_rebuilt_crew_is_counted_and_the_hooks_stay_installed_once
    old = robot('Tobor', 'gpt-4o-mini', 1000, 500, 'Before.')
    old.run('first')
    fresh = robot('Tobor', 'gpt-4o-mini', 1000, 500, 'After.')
    factory = Object.new
    factory.define_singleton_method(:rebuild) { |_config, **| fresh }
    AIA.stubs(:client=)
    before = @hooks.registrations.map(&:handler_class)

    rebuilt = AIA::LearningRefresh.new(factory: factory).call(@config, old, forget: []).client
    AIA::TurnRecorder.install!
    rebuilt.run('second')

    assert_equal 3000, @tracker.total_tokens
    assert_equal 0, @tracker.turn_count
    assert_equal before, @hooks.registrations.map(&:handler_class)
  end

  def test_a_run_that_reports_no_tokens_is_not_listed
    robot('Quiet', 'gpt-4o-mini', 0, 0, 'ok').run('hello')

    assert_empty @tracker.turns
  end
end
