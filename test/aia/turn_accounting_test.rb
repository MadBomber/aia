# frozen_string_literal: true

# test/aia/turn_accounting_test.rb
#
# What the session tracker shows for a plain chief turn and for a
# multi-model turn: the turn counter, the token and cost totals, and the
# /cost CSV. Real RobotLab robots run, with their LLM call (#ask) replaced,
# so no request is made. These numbers pin the behaviour turn recording had
# before it moved onto a robot_lab hook.

require_relative '../test_helper'
require_relative '../../lib/aia'
require 'ostruct'

class TurnAccountingTest < Minitest::Test
  # Presents a turn the way ChatLoop and SpecialModeHandler do.
  class Presenter
    include AIA::ContentExtractor
  end

  def setup
    @hooks = RobotLab::HookRegistry.new
    RobotLab.stubs(:hooks).returns(@hooks)
    @tracker = AIA::SessionTracker.new
    AIA.stubs(:session_tracker).returns(@tracker)
    @config = OpenStruct.new(models: [OpenStruct.new(name: 'gpt-4o-mini')],
                             output: OpenStruct.new(file: nil), flags: OpenStruct.new(tokens: false))
    AIA.stubs(:config).returns(@config)
    @ui = stub_everything('ui_presenter')
    TTY::Spinner.stubs(:new).returns(stub_everything('spinner'))
  end

  # A real robot whose LLM call answers +reply+ with the given token counts.
  def robot(name, model, input, output, reply)
    RobotLab.build(name: name, model: model, system_prompt: 'Be brief.').tap do |bot|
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
end
