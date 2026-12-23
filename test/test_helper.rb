# frozen_string_literal: true

# SimpleCov is started by the Rakefile prelude (require "simplecov_helper")
# before minitest/autorun registers its at_exit. This require is a no-op
# when loaded that way; it only takes effect when running a single test file
# directly (e.g. ruby -Ilib:test test/foo_test.rb).
require_relative "simplecov_helper"

require "fileutils"
require "ostruct" # OpenStruct test doubles; a bundled gem since Ruby 4.0
require "debug_me"
include DebugMe

TEST_TMPDIR = File.expand_path("tmp", __dir__) unless defined?(TEST_TMPDIR)
FileUtils.mkdir_p(TEST_TMPDIR)
ENV["TMPDIR"] = TEST_TMPDIR
ENV["TMP"]    = TEST_TMPDIR
ENV["TEMP"]   = TEST_TMPDIR

# Keep the developer's own settings out of the suite: an exported AIA_*
# variable or ~/.config/aia/aia.yml would otherwise override the defaults the
# tests assert on. The config loader falls back to ~/.config when nothing
# exists under XDG_CONFIG_HOME, so the stand-in file has to be there.
TEST_XDG_CONFIG_HOME = File.join(TEST_TMPDIR, "xdg_config") unless defined?(TEST_XDG_CONFIG_HOME)
FileUtils.mkdir_p(File.join(TEST_XDG_CONFIG_HOME, "aia"))
File.write(File.join(TEST_XDG_CONFIG_HOME, "aia", "aia.yml"), "{}\n")
ENV["XDG_CONFIG_HOME"] = TEST_XDG_CONFIG_HOME
ENV.delete_if { |name, _| name.start_with?("AIA_") }

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)

require "minitest/autorun"
require "minitest/reporters"
require "mocha/minitest"
require "lumberjack"

# Tests build robots on ruby_llm's claude_code provider, which must be told
# whose login to use. They never call it.
require "ruby_llm"
RubyLLM.config.claude_code_home = Dir.home

# rubocop:disable Style/FileOpen, Style/GlobalStdStream, Layout/LineLength
$stdout = File.open("test_output.txt", "w").tap { |f| f.sync = true }

class TerminalSummaryReporter < Minitest::Reporters::BaseReporter
  def report
    super
    ok    = failures.zero? && errors.zero?
    badge = ok ? "\e[32mPASS\e[0m" : "\e[31mFAIL\e[0m"
    STDOUT.puts "[#{badge}] #{count} tests, #{failures} failures, #{errors} errors, #{skips} skips (#{format('%.2f', total_time)}s) — see test_output.txt"
    STDOUT.flush
  end
end
# rubocop:enable Style/FileOpen, Style/GlobalStdStream, Layout/LineLength

Minitest::Reporters.use! [
  Minitest::Reporters::DefaultReporter.new(color: false, slow_count: 5),
  TerminalSummaryReporter.new
]

# Prevent AIA's exit calls from terminating the test process mid-run.
# The guard is active only while a test is executing (see Minitest::Test
# hooks below), so it suppresses aia's exits but leaves Minitest's own exits
# alone: its non-zero status when a test fails, and the exit it raises while
# parsing an unknown command-line option, both reach the shell.
module TestExitGuard
  @active = false
  class << self
    attr_accessor :active
  end
end

module Kernel
  alias original_exit exit
  def exit(status = true)
    if TestExitGuard.active
      warn "exit(#{status}) suppressed during test run"
      [0, true].include?(status)
    else
      original_exit(status)
    end
  end

  alias original_exit! exit!
  def exit!(status = false)
    if TestExitGuard.active
      warn "exit!(#{status}) suppressed during test run"
      [0, true].include?(status)
    else
      original_exit!(status)
    end
  end
end

require "aia"

AIA::LoggerManager.test_mode!(level: :debug)

# Builds LLM results with the same shape aia gets at runtime: a
# RobotLab::RobotResult whose #raw is a ruby_llm 2.x RubyLLM::Message
# (token counts under Message#tokens, not #input_tokens).
module LLMResultFactory
  def ruby_llm_message(input_tokens:, output_tokens:, model_id: nil, content: 'ok')
    RubyLLM::Message.new(
      role: :assistant, content: content, model: model_id,
      input_tokens: input_tokens, output_tokens: output_tokens
    )
  end

  def robot_result(input_tokens:, output_tokens:, model_id: nil, robot_name: 'Spark', reply: 'ok', duration: nil)
    raw = ruby_llm_message(input_tokens: input_tokens, output_tokens: output_tokens, model_id: model_id, content: reply)
    RobotLab::RobotResult.new(
      robot_name: robot_name,
      output: [RobotLab::TextMessage.new(role: 'assistant', content: reply)],
      raw: raw,
      input_tokens: input_tokens,
      output_tokens: output_tokens
    ).tap { |result| result.duration = duration }
  end
end

module Minitest
  class Test
    def before_setup
      super
      TestExitGuard.active = true
      AIA::LoggerManager.clear_test_logs! if AIA::LoggerManager.test_mode?
    end

    def after_teardown
      TestExitGuard.active = false
      super
    end
  end
end
