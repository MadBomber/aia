# frozen_string_literal: true

# test/aia/learning_refresh_test.rb
#
# AIA::LearningRefresh with a fake factory and crew: what /forget carries
# over when it rebuilds the crew, in which order, and what a failure leaves.

require_relative '../test_helper'
require_relative '../../lib/aia'

class LearningRefreshTest < Minitest::Test
  Bot = Struct.new(:name, :learnings, :messages, :model, :provider, :system_prompt, keyword_init: true) do
    def learn(text) = learnings << text

    def replace_messages(list)
      LearningRefreshTest.log << [:carry, name]
      self.messages = list
      self
    end
  end

  class << self
    attr_accessor :log
  end

  Crewish = Struct.new(:crew)

  def bot(name, learnings: [], messages: [])
    Bot.new(name: name, learnings: learnings, messages: messages, model: 'm', provider: 'p', system_prompt: "I am #{name}")
  end

  def setup
    self.class.log = []
    @old   = Crewish.new([bot('Tobor', learnings: %w[keep drop], messages: %w[hi]),
                          bot('helper', learnings: %w[drop mine], messages: %w[yo])])
    @fresh = Crewish.new([bot('Tobor')])
    @factory = Object.new
    fresh = @fresh
    @factory.define_singleton_method(:rebuild) do |_config, **|
      LearningRefreshTest.log << [:rebuild]
      fresh
    end
    AIA.stubs(:client=).with { LearningRefreshTest.log << [:assign] }
  end

  def log = self.class.log

  # A crew whose recruit adds a Bot to +fresh+ (recording the spec), or
  # raises +error+.
  def crew(recruited = [], error: nil)
    Object.new.tap do |crew|
      crew.define_singleton_method(:recruit) do |spec, into|
        LearningRefreshTest.log << [:recruit, spec[:name]]
        raise error if error

        recruited << spec
        Bot.new(name: spec[:name], learnings: [], messages: []).tap { into.crew << it }
      end
    end
  end

  def test_recruits_and_conversations_come_back
    recruited = []

    result = AIA::LearningRefresh.new(factory: @factory, crew: crew(recruited)).call(nil, @old, forget: ['drop'])

    assert_empty result.lost
    assert_equal [{ name: 'helper', model: 'm', provider: 'p', system_prompt: 'I am helper' }], recruited
    helper = @fresh.crew.last
    assert_equal ['mine'], helper.learnings
    assert_equal %w[yo], helper.messages
    assert_equal %w[hi], @fresh.crew.first.messages
  end

  def test_the_new_crew_is_put_in_place_last
    AIA::LearningRefresh.new(factory: @factory, crew: crew).call(nil, @old, forget: ['drop'])

    assert_equal [[:rebuild], [:carry, 'Tobor'], [:recruit, 'helper'], [:carry, 'helper'], [:assign]], log
  end

  def test_a_recruit_that_cannot_come_back_is_named_with_the_reason
    result = AIA::LearningRefresh.new(factory: @factory, crew: crew(error: AIA::CrewError.new('no'))).call(nil, @old, forget: [])

    assert_equal ['helper (no)'], result.lost
    assert_same @fresh, result.client
    assert_equal [:assign], log.last
  end

  def test_any_recruit_error_is_reported_and_the_rest_carries_on
    result = AIA::LearningRefresh.new(factory: @factory, crew: crew(error: RuntimeError.new('model gone'))).call(nil, @old, forget: [])

    assert_equal ['helper (model gone)'], result.lost
    assert_equal %w[hi], @fresh.crew.first.messages
  end

  def test_a_failed_rebuild_leaves_the_running_crew
    AIA.unstub(:client=)
    AIA.expects(:client=).never
    @factory.define_singleton_method(:rebuild) { |_config, **| raise 'no model' }

    error = assert_raises(AIA::LearningRefresh::Failed) { AIA::LearningRefresh.new(factory: @factory, crew: crew).call(nil, @old, forget: ['drop']) }
    assert_equal 'rebuilding the crew failed (no model)', error.message
  end

  def test_a_failed_carry_over_leaves_the_running_crew
    AIA.unstub(:client=)
    AIA.expects(:client=).never
    @fresh.crew.first.define_singleton_method(:replace_messages) { |_list| raise IOError, 'broken' }

    assert_raises(AIA::LearningRefresh::Failed) { AIA::LearningRefresh.new(factory: @factory, crew: crew).call(nil, @old, forget: ['drop']) }
  end

  def test_the_forgotten_learnings_are_left_out_of_the_robots_built
    AIA::Learnings.stubs(:store).returns(stub(entries: %w[keep drop]))
    seen  = nil
    fresh = @fresh
    @factory.define_singleton_method(:rebuild) do |_config, **|
      seen = AIA::Learnings.stored
      fresh
    end

    AIA::LearningRefresh.new(factory: @factory, crew: crew).call(nil, @old, forget: ['drop'])

    assert_equal ['keep'], seen
    assert_equal %w[keep drop], AIA::Learnings.stored, 'still saved until /forget removes it'
  end
end
