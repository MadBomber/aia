# frozen_string_literal: true

# test/aia/debate_convergence_test.rb
#
# /debate ends when a round says much the same as the round before it:
# SimilarityScorer's score of the two rounds reaches
# DebateHandler::SIMILARITY_THRESHOLD. The scorer fits TF-IDF on just those
# two texts, so words both rounds use weigh less than words only one uses.
# These tests pin what that means for the debate: identical rounds score
# highest, then paraphrases, then unrelated text; a round that repeats the
# last one converges; a round in which the robots reword every point does
# not, even though it shares the speakers and the topic. (A plain
# term-frequency score, RobotLab::Convergence.similarity, rates such rounds
# near or above the threshold, which would end most debates after round two.)

require_relative '../test_helper'
require_relative '../../lib/aia'
require_relative '../../lib/aia/debate_handler'

class DebateConvergenceTest < Minitest::Test
  ANSWER = "Ruby's garbage collector uses a generational mark-and-sweep design. Young objects are " \
           'collected frequently in minor collections, while old objects are promoted and scanned only ' \
           'during major collections, which keeps pause times short for most programs.'
  PARAPHRASE = 'The Ruby GC is generational: it marks and sweeps. Newly created objects get collected often ' \
               'by minor GC runs; objects that survive are promoted to the old generation, which is only ' \
               'scanned by major GC runs, so most programs see short pauses.'
  UNRELATED = 'Sourdough bread needs a lively starter, a long cold fermentation in the refrigerator, and a ' \
              'very hot Dutch oven so the crust blisters and the crumb opens up.'

  ROUND = [
    'Alice: Postgres is the better default because transactions are reliable.',
    'Alice: Its JSONB columns cover most document-store needs.',
    'Alice: Operational tooling for backups and replication is mature.',
    'Alice: Teams already know SQL, which lowers onboarding cost.',
    'Bob: MongoDB suits rapidly changing schemas in early prototypes.',
    'Bob: Horizontal sharding is built in and simple to start.',
    'Bob: However, multi-document transactions add latency.',
    'Bob: For this payments system, strict consistency matters most.'
  ].freeze
  REWORDED = [
    'Alice: I still prefer Postgres since its transactional guarantees are dependable.',
    'Alice: JSONB handles the semi-structured data we expect.',
    'Alice: Backup and replication tools have years of production use.',
    'Alice: Engineers are fluent in SQL, so ramp-up is quicker.',
    'Bob: I concede schema flexibility is less important for payments.',
    'Bob: Sharding is not needed at the projected volume.',
    'Bob: Transaction latency in MongoDB is a real drawback here.',
    'Bob: Consistency requirements point to Postgres.'
  ].freeze

  def score(text_a, text_b) = AIA::SimilarityScorer.score([text_a, text_b])[1]

  def test_identical_scores_above_paraphrase_above_unrelated
    identical  = score(ANSWER, ANSWER)
    paraphrase = score(ANSWER, PARAPHRASE)
    unrelated  = score(ANSWER, UNRELATED)

    assert_in_delta 1.0, identical, 1e-9
    assert_operator identical, :>, paraphrase
    assert_operator paraphrase, :>, unrelated
  end

  def test_rewording_more_of_a_round_lowers_the_score
    scores = (0..ROUND.size).map do |reworded|
      score(ROUND.join(' '), (REWORDED.first(reworded) + ROUND.drop(reworded)).join(' '))
    end

    assert_equal scores.sort.reverse, scores
  end

  # --- what the debate decides ----------------------------------------------------

  def handler = AIA::DebateHandler.new(robot: nil, ui_presenter: nil, tracker: nil)

  def round(texts) = texts.each_with_index.map { |text, i| { robot: "R#{i}", content: text } }

  def converged?(previous, current)
    handler.send(:converged?, 1, round(current), round(previous))
  end

  def test_a_round_that_repeats_the_last_one_converges
    assert converged?(ROUND, ROUND)
  end

  def test_a_round_with_one_point_reworded_still_converges
    assert converged?(ROUND, [REWORDED.first, *ROUND.drop(1)])
  end

  def test_a_round_that_rewords_every_point_does_not_converge
    refute converged?(ROUND, REWORDED)
  end
end
