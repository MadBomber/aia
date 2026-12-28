# frozen_string_literal: true

# test/aia/config/output_file_setting_test.rb
#
# AIA_OUTPUT__FILE takes a path, or false to write no output file.

require_relative '../../test_helper'
require_relative '../../../lib/aia'

class OutputFileSettingTest < Minitest::Test
  def setup
    @saved_env = ENV.fetch('AIA_OUTPUT__FILE', nil)
  end

  def teardown
    @saved_env.nil? ? ENV.delete('AIA_OUTPUT__FILE') : ENV['AIA_OUTPUT__FILE'] = @saved_env
  end

  def test_false_turns_the_output_file_off
    ENV['AIA_OUTPUT__FILE'] = 'false'

    assert_equal false, AIA::Config.new.output.file
  end

  def test_a_path_is_kept
    ENV['AIA_OUTPUT__FILE'] = 'out.md'

    assert_equal 'out.md', AIA::Config.new.output.file
  end

  def test_a_command_line_file_wins_over_false
    ENV['AIA_OUTPUT__FILE'] = 'false'

    assert_equal 'cli.md', AIA::Config.new(overrides: { output: 'cli.md' }).output.file
  end
end
