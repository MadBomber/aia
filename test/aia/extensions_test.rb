# frozen_string_literal: true

# test/aia/extensions_test.rb
#
# AIA::Extensions: loading an optional robot_lab extension gem on demand,
# the one line when it is missing, and the banner labels. The require and
# the detection are stand-ins; no gem is loaded here.

require_relative '../test_helper'
require_relative '../../lib/aia'

class ExtensionsTest < Minitest::Test
  def setup
    AIA::Extensions.reset!
    @loaded  = []
    @lines   = []
    @require = []
    AIA::Extensions.detector = ->(ext) { @loaded.include?(ext) }
    AIA::Extensions.notifier = ->(line) { @lines << line }
  end

  def teardown
    AIA::Extensions.reset!
  end

  def installed(*exts)
    AIA::Extensions.loader = lambda do |path|
      @require << path
      ext = exts.find { path.end_with?(it.to_s) }
      raise LoadError, "cannot load such file -- #{path}" unless ext

      @loaded << ext
    end
  end

  def test_the_table_names_each_gem_its_require_path_and_extension
    entry = AIA::Extensions.entry(:document_store)

    assert_equal 'robot_lab-document_store', entry.name
    assert_equal 'robot_lab/document_store', entry.require_path
    assert_equal :document_store, entry.extension
    assert_equal %i[audit document_store durable sandbox], AIA::Extensions::TABLE.keys
  end

  def test_a_loaded_gem_is_not_required_again
    @loaded << :audit
    installed

    assert_equal 'robot_lab-audit', AIA::Extensions.require!(:audit, setting: 'audit.db', outcome: 'x').name
    assert_empty @require
    assert_empty @lines
  end

  def test_an_installed_gem_is_loaded_quietly
    installed(:audit)

    assert AIA::Extensions.available?(:audit)
    assert_equal ['robot_lab/audit'], @require
    assert_empty @lines
  end

  def test_a_missing_gem_is_one_line_once
    installed

    gemfile = ENV.delete('BUNDLE_GEMFILE')
    2.times { assert_nil AIA::Extensions.require!(:audit, setting: 'audit.db', outcome: 'Continuing without the audit log.') }
    ENV['BUNDLE_GEMFILE'] = gemfile if gemfile

    assert_equal ['audit.db needs the robot_lab-audit gem, which could not be loaded: gem install robot_lab-audit. ' \
                  'Continuing without the audit log.'], @lines
  end

  def test_available_says_nothing_when_missing
    installed

    refute AIA::Extensions.available?(:sandbox)
    assert_empty @lines
  end

  def test_problem_returns_the_line_without_showing_it
    installed

    line = AIA::Extensions.problem(:sandbox, setting: 'sandbox.enabled', outcome: 'Stop.')

    assert_match(/\Asandbox.enabled needs the robot_lab-sandbox gem, .*gem install robot_lab-sandbox.* Stop\.\z/, line)
    assert_empty @lines
  end

  def test_a_dependency_that_fails_to_load_is_named
    AIA::Extensions.loader = ->(_path) { raise LoadError, 'cannot load such file -- htm' }

    line = AIA::Extensions.problem(:durable, setting: 'memory.durable', outcome: 'x')

    assert_includes line, 'could not be loaded (cannot load such file -- htm)'
  end

  def test_a_gem_that_does_not_register_itself_is_not_loaded
    AIA::Extensions.loader = ->(_path) {}

    line = AIA::Extensions.problem(:audit, setting: 'audit.db', outcome: 'x')

    assert_includes line, 'could not be loaded (it loaded but did not register itself with robot_lab)'
  end

  def test_bundler_hint
    assert_equal '', AIA::Extensions.bundler_hint('robot_lab-audit', nil)
    assert_equal " (aia runs under Bundler: add gem 'robot_lab-audit' to /x/Gemfile)",
                 AIA::Extensions.bundler_hint('robot_lab-audit', '/x/Gemfile')
  end

  def test_active_and_labels
    assert_empty AIA::Extensions.active
    AIA::Extensions.activate(:audit)
    AIA::Extensions.activate(:document_store)
    AIA::Extensions.activate(:audit)

    assert_equal %i[audit document_store], AIA::Extensions.active
    assert AIA::Extensions.active?(:audit)
    refute AIA::Extensions.active?(:sandbox)
    specs = { 'robot_lab-audit' => Struct.new(:version).new('0.6.1') }
    assert_equal ['robot_lab-audit v0.6.1', 'robot_lab-document_store'], AIA::Extensions.labels(specs)
  end

  def test_the_default_detector_asks_robot_lab
    AIA::Extensions.reset!
    RobotLab.expects(:extension_loaded?).with(:durable).returns(false)

    refute AIA::Extensions.loaded?(:durable)
  end

  def test_the_banner_lists_active_extensions
    AIA::Extensions.activate(:audit)

    assert_includes AIA::Utility.send(:banner_libs), 'robot_lab-audit'
  end
end
