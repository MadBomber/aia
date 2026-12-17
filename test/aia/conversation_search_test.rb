# frozen_string_literal: true

# test/aia/conversation_search_test.rb
#
# /search over real RobotLab robots' conversations (robot_lab's
# search_history; no LLM call is made).

require_relative '../test_helper'
require_relative '../../lib/aia'

class ConversationSearchTest < Minitest::Test
  Hit = RobotLab::Robot::HistorySearch::HistoryResult

  def robot(name, turns)
    RobotLab.build(name: name, model: 'gpt-4o-mini', system_prompt: 'You know a lot about sourdough starters.').tap do |bot|
      turns.each { |role, content| bot.chat.add_message(role: role, content: content) }
    end
  end

  def setup
    @tobor = robot('Tobor', [
                     [:user, 'Tell me about baking sourdough bread with a starter at home'],
                     [:assistant, 'Sourdough bread needs an active starter, flour, water and salt, plus a long proof.'],
                     [:tool, 'sourdough starter hydration table from the tool, sourdough starter'],
                     [:user, 'How do ruby hashes handle default values for missing keys'],
                     [:assistant, 'Ruby hashes return the default value or call the default proc for a missing key.']
                   ])
    @spark = robot('Spark', [[:user, 'Which python web framework is best for a small json api']])
    @robots = { 'Tobor' => @tobor, 'Spark' => @spark }
  end

  def search(*args) = AIA::ConversationSearch.call(args, robots: @robots, chief: @tobor)

  def test_lists_user_and_assistant_hits_on_the_chief_best_first
    report = search('sourdough', 'starter')
    lines  = report.lines.map(&:chomp)

    assert_equal %q(Messages in Tobor's conversation matching "sourdough starter" (best first):), lines.first
    assert_match(/\A  #2 \[User\] \d\.\d\d  Tell me about baking sourdough/, lines[1])
    assert_match(/\A  #3 \[Assistant\] \d\.\d\d  Sourdough bread needs/, lines[2])
    assert_equal 3, lines.size, 'the system prompt and the tool result are left out'
  end

  def test_a_leading_mention_searches_that_crew_member
    report = search('@spark', 'python', 'framework')

    assert_match(/\AMessages in Spark's conversation matching "python framework"/, report)
    assert_includes report, '#2 [User]'
  end

  # "/search @param docs" with no robot named param: the @word is part of the
  # query, searched on the chief.
  def test_a_leading_at_word_that_names_no_robot_is_part_of_the_query
    report = search('@hashes', 'ruby')

    assert_match(/\AMessages in Tobor's conversation matching "@hashes ruby"/, report)
    assert_includes report, '[User]'
  end

  def test_an_empty_query_shows_usage
    assert_equal AIA::ConversationSearch::USAGE, search
    assert_equal AIA::ConversationSearch::USAGE, search('@spark')
  end

  def test_no_hits
    assert_equal %q(No messages in Tobor's conversation match "kubernetes".), search('kubernetes')
  end

  def test_keeps_the_best_five
    8.times { |n| @tobor.chat.add_message(role: :user, content: "kubernetes pods #{'kubernetes ' * n}and other words here") }

    found = AIA::ConversationSearch.hits(@tobor, 'kubernetes')

    assert_equal 5, found.size
    assert_equal found.sort_by { -it.score }, found
  end

  def test_scores_agree_with_robot_lab_without_learnings
    ours   = AIA::ConversationSearch.hits(@tobor, 'ruby hashes default values')
    theirs = @tobor.search_history('ruby hashes default values', limit: 25).select { %i[user assistant].include?(it.role) }

    assert_equal theirs.first(5), ours
  end

  def test_the_learnings_block_does_not_score
    block = "LEARNINGS FROM PREVIOUS RUNS:\n- Answer in metric units.\n\n"
    @tobor.chat.add_message(role: :user, content: "#{block}How do ruby hashes handle default values for missing keys")
    @tobor.chat.add_message(role: :user, content: 'Please convert the distance in metric units for me')

    found = AIA::ConversationSearch.hits(@tobor, 'metric units')

    assert_equal ['Please convert the distance in metric units for me'], found.map(&:text)
  end

  def test_without_the_classifier_gem_says_so_in_one_line
    RobotLab::TextAnalysis.stubs(:require_classifier!).raises(RobotLab::DependencyError, "The 'classifier' gem is required")

    assert_equal "Error: The 'classifier' gem is required", search('anything')
  end

  def test_excerpt_flattens_and_trims
    assert_equal 'a b c', AIA::ConversationSearch.excerpt("a\n  b\tc ")
    long = AIA::ConversationSearch.excerpt('x' * 300)
    assert_equal 100, long.length
    assert long.end_with?('...')
  end
end
