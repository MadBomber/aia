# frozen_string_literal: true

# test/aia/learning_refresh_test.rb
#
# AIA::LearningRefresh with a fake factory and crew: what /forget carries
# over when it rebuilds the crew.

require_relative '../test_helper'
require_relative '../../lib/aia'

class LearningRefreshTest < Minitest::Test
  Bot = Struct.new(:name, :learnings, :messages, :model, :provider, :system_prompt, keyword_init: true) do
    def learn(text) = learnings << text

    def replace_messages(list)
      self.messages = list
      self
    end
  end

  Crewish = Struct.new(:crew)

  def bot(name, learnings: [], messages: [])
    Bot.new(name: name, learnings: learnings, messages: messages, model: 'm', provider: 'p', system_prompt: "I am #{name}")
  end

  def setup
    @old   = Crewish.new([bot('Tobor', learnings: %w[keep drop], messages: %w[hi]),
                          bot('helper', learnings: %w[drop mine], messages: %w[yo])])
    @fresh = Crewish.new([bot('Tobor')])
    @factory = Object.new
    fresh = @fresh
    @factory.define_singleton_method(:rebuild) { |_config, **| fresh }
    AIA.stubs(:client=)
    AIA.stubs(:client).returns(@fresh)
  end

  def test_recruits_and_conversations_come_back
    recruited = []
    crew = Object.new
    fresh = @fresh
    crew.define_singleton_method(:recruit) do |spec|
      recruited << spec
      Bot.new(name: spec[:name], learnings: [], messages: []).tap { fresh.crew << it }
    end

    result = AIA::LearningRefresh.new(factory: @factory, crew: crew).call(nil, @old, forget: ['drop'])

    assert_empty result.lost
    assert_equal [{ name: 'helper', model: 'm', provider: 'p', system_prompt: 'I am helper' }], recruited
    helper = @fresh.crew.last
    assert_equal ['mine'], helper.learnings
    assert_equal %w[yo], helper.messages
    assert_equal %w[hi], @fresh.crew.first.messages
  end

  def test_a_recruit_that_cannot_come_back_is_named
    crew = Object.new
    crew.define_singleton_method(:recruit) { |_spec| raise AIA::CrewError, 'no' }

    result = AIA::LearningRefresh.new(factory: @factory, crew: crew).call(nil, @old, forget: [])

    assert_equal ['helper'], result.lost
    assert_same @fresh, result.client
  end
end
