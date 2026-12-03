# frozen_string_literal: true

# test/aia/learning_report_test.rb
#
# AIA::LearningReport: /learnings output and /forget numbering.

require_relative '../test_helper'
require_relative '../../lib/aia/learning_report'

class LearningReportTest < Minitest::Test
  def test_catalog_numbers_held_learnings_first_then_saved_only
    held = { 'Tobor' => %w[a b], 'Alice' => %w[b c] }

    assert_equal %w[a b c d], AIA::LearningReport.catalog(held, %w[c d])
  end

  def test_render_without_learnings
    assert_equal "No learnings yet. Teach one with /learn TEXT.\nfooter",
                 AIA::LearningReport.render({ 'Tobor' => [] }, [], footer: 'footer')
  end

  def test_render_indents_multi_line_learnings
    text = AIA::LearningReport.render({ 'Tobor' => ["one\ntwo"] }, [])

    assert_equal "Learnings (Tobor):\n  1. one\n      two  [this session only]", text
  end

  def test_robots_without_learnings_are_left_out
    text = AIA::LearningReport.render({ 'Tobor' => ['a'], 'Alice' => [] }, ['a'])

    assert_equal "Learnings (Tobor):\n  1. a  [saved]", text
  end

  def test_saved_only_learnings_are_listed_on_their_own
    text = AIA::LearningReport.render({}, ['a'])

    assert_equal "Learnings:\nSaved, not loaded into any robot:\n  1. a  [saved]", text
  end

  def test_quote_shortens_and_flattens
    assert_equal '"a b"', AIA::LearningReport.quote("a\n  b")
    quoted = AIA::LearningReport.quote('x' * 100)

    assert_equal AIA::LearningReport::PREVIEW + 2, quoted.length
    assert quoted.end_with?('..."')
  end

  def test_names
    assert_equal '', AIA::LearningReport.names([])
    assert_equal 'Tobor', AIA::LearningReport.names(['Tobor'])
    assert_equal 'Tobor and Alice', AIA::LearningReport.names(%w[Tobor Alice])
    assert_equal 'Tobor, Alice and Bob', AIA::LearningReport.names(%w[Tobor Alice Bob])
  end
end
