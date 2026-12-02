# frozen_string_literal: true

# test/aia/audit_log_test.rb
#
# audit.db: robot_lab-audit turned on once, before any robot runs. The real
# gem (a development dependency) writes to a SQLite file in a temp
# directory; its hook goes on a registry of this test's own.

require_relative '../test_helper'
require 'tmpdir'
require_relative '../../lib/aia'

class AuditLogTest < Minitest::Test
  def setup
    @dir      = Dir.mktmpdir('audit_log')
    @registry = RobotLab::HookRegistry.new
    @lines    = []
    RobotLab.stubs(:hooks).returns(@registry)
    AIA::AuditLog.reset!
    AIA::Extensions.reset!
    AIA::Extensions.notifier = ->(line) { @lines << line }
  end

  def teardown
    RobotLab::Audit::Hook.event_log = nil if defined?(RobotLab::Audit::Hook)
    AIA::AuditLog.reset!
    AIA::Extensions.reset!
    FileUtils.rm_rf(@dir)
  end

  def config(db = nil)
    config = AIA::Config.new
    config.audit.db = db
    config
  end

  def db_path = File.join(@dir, 'logs', 'audit.db')

  def missing_gem!
    AIA::Extensions.detector = ->(_ext) { false }
    AIA::Extensions.loader   = ->(path) { raise LoadError, "cannot load such file -- #{path}" }
  end

  def test_unset_loads_nothing_and_says_nothing
    AIA::Extensions.loader = ->(_path) { flunk 'nothing should be required' }

    assert_nil AIA::AuditLog.enable(config, registry: @registry)
    assert_empty @registry.registrations
    assert_empty @lines
    assert_empty AIA::Extensions.active
  end

  def test_set_with_the_gem_missing_is_one_line_and_no_log
    missing_gem!

    assert_nil AIA::AuditLog.enable(config(db_path), registry: @registry)
    assert_nil AIA::AuditLog.enable(config(db_path), registry: @registry)

    assert_equal 1, @lines.size
    assert_match(/\Aaudit.db needs the robot_lab-audit gem.*gem install robot_lab-audit.*Continuing without the audit log\.\z/,
                 @lines.first)
    assert_empty @registry.registrations
    refute File.exist?(db_path)
  end

  def test_set_with_the_gem_enables_it_once
    path = AIA::AuditLog.enable(config(db_path), registry: @registry)

    assert_equal db_path, path
    assert_equal [RobotLab::Audit::Hook], @registry.registrations.map(&:handler_class)
    assert_equal 0o600, File.stat(db_path).mode & 0o777
    assert_equal 0o700, File.stat(File.dirname(db_path)).mode & 0o777
    assert_equal [:audit], AIA::Extensions.active

    assert_equal db_path, AIA::AuditLog.enable(config(db_path), registry: @registry)
    assert_equal 1, @registry.registrations.size
  end

  def test_the_hook_records_tool_calls_in_the_file
    AIA::AuditLog.enable(config(db_path), registry: @registry)
    ctx = Struct.new(:local, :robot, :tool_name, :tool_args, :tool_result, :tool_error)
                .new(OpenStruct.new, OpenStruct.new(name: 'Tobor'), 'read_file', { path: 'a.rb' }, 'secret', nil)

    RobotLab::Audit::Hook.before_tool_call(ctx)
    RobotLab::Audit::Hook.after_tool_call(ctx)

    rows = SQLite3::Database.new(db_path).execute('SELECT robot_name, tool_name, input, output FROM audit_events')
    assert_equal [['Tobor', 'read_file', '{"path":"a.rb"}', '"secret"']], rows
  end

  def test_an_existing_directory_keeps_its_permissions
    FileUtils.mkdir_p(File.dirname(db_path))
    File.chmod(0o750, File.dirname(db_path))

    AIA::AuditLog.enable(config(db_path), registry: @registry)

    assert_equal 0o750, File.stat(File.dirname(db_path)).mode & 0o777
    assert_equal 0o600, File.stat(db_path).mode & 0o777
  end

  def test_an_existing_file_keeps_its_permissions
    FileUtils.mkdir_p(File.dirname(db_path))
    File.write(db_path, '')
    File.chmod(0o640, db_path)

    AIA::AuditLog.enable(config(db_path), registry: @registry)

    assert_equal 0o640, File.stat(db_path).mode & 0o777
  end

  def test_a_hook_already_registered_only_gets_the_database
    require 'robot_lab/audit'
    @registry.on(RobotLab::Audit::Hook)

    AIA::AuditLog.enable(config(db_path), registry: @registry)

    assert_equal 1, @registry.registrations.size
    assert_instance_of RobotLab::Audit::EventLog, RobotLab::Audit::Hook.event_log
  end

  # The audit hook and aia's own hooks share the global registry; the
  # hooks: list cannot register the audit hook a second time.
  def test_it_coexists_with_aias_hooks
    AIA::TurnRecorder.install!(@registry)
    AIA::AuditLog.enable(config(db_path), registry: @registry)
    AIA::TurnRecorder.install!(@registry)

    assert_equal [AIA::TurnRecorder, RobotLab::Audit::Hook], @registry.registrations.map(&:handler_class)
    error = assert_raises(AIA::ConfigurationError) do
      AIA::ConfigHooks.install(OpenStruct.new(hooks: ['RobotLab::Audit::Hook']), @registry)
    end
    assert_equal 'hooks: RobotLab::Audit::Hook is already registered', error.message
  end

  def test_an_enabler_can_stand_in_for_the_gem
    AIA::Extensions.detector = ->(_ext) { true }
    calls = []

    AIA::AuditLog.enable(config(db_path), registry: @registry, enabler: ->(db, reg) { calls << [db, reg] })

    assert_equal [[db_path, @registry]], calls
  end
end
