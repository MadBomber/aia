# frozen_string_literal: true

# test/aia/learnings_test.rb
#
# The session's learnings setup (AIA::Learnings), the :learn hook that saves
# new learnings (AIA::LearningRecorder) and the quiet replay into robots
# (AIA::LearningReplay). Real RobotLab robots are used; no LLM call is made.
# The hook is installed on a registry of this test's own (RobotLab.hooks is
# stubbed), and the store lives in a temporary directory.

require_relative '../test_helper'
require 'tmpdir'
require_relative '../../lib/aia'

class LearningsTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir('learnings')
    @hooks = RobotLab::HookRegistry.new
    RobotLab.stubs(:hooks).returns(@hooks)
    @notes = []
    AIA::Learnings.reset!
    AIA::LearningRecorder.drain
  end

  def teardown
    AIA::Learnings.reset!
    AIA::LearningRecorder.drain
    FileUtils.rm_rf(@dir)
  end

  def config(enabled: true, scope: 'global', role: '')
    config = AIA::Config.new
    config.learnings.enabled = enabled
    config.learnings.scope   = scope
    config.learnings.dir     = @dir
    config.prompts.role      = role
    config
  end

  def start(writable: true, **)
    AIA::Learnings.start(config(**), writable: writable, cwd: @dir, notify: ->(line) { @notes << line })
  end

  def robot(name = 'Tobor')
    RobotLab.build(name: name, model: 'gpt-4o-mini', system_prompt: 'Be brief.')
  end

  def saved
    File.read(File.join(@dir, 'global.md'))
  end

  # --- Learnings.start ------------------------------------------------------------

  def test_disabled_sets_up_nothing
    assert_equal 0, start(enabled: false)
    assert_nil AIA::Learnings.store
    assert_nil AIA::Learnings.writable_store
    assert_empty AIA::Learnings.stored
    assert_empty @notes
    assert_empty @hooks.registrations
    assert_empty Dir.children(@dir)
  end

  def test_enabled_installs_the_hook_once_and_is_quiet_without_learnings
    assert_equal 0, start
    start

    assert_equal(1, @hooks.registrations.count { it.handler_class == AIA::LearningRecorder })
    assert_empty @notes
    assert_equal File.join(@dir, 'global.md'), AIA::Learnings.store.path
  end

  def test_enabled_announces_what_was_loaded
    File.write(File.join(@dir, 'global.md'), "- one\n- two\n")

    assert_equal 2, start

    assert_equal ['Loaded 2 learnings (scope: global)'], @notes
    assert_equal %w[one two], AIA::Learnings.stored
  end

  def test_role_scope_without_a_role_says_so
    start(scope: 'role')

    assert_equal ['Note: learnings.scope is role but no role is set; using the global learnings.'], @notes
  end

  def test_a_one_shot_run_reads_but_does_not_write
    start(writable: false)

    refute_nil AIA::Learnings.store
    assert_nil AIA::Learnings.writable_store
  end

  def test_unsaved_note_only_once_and_only_when_disabled
    start
    assert_nil AIA::Learnings.unsaved_note

    start(enabled: false)
    assert_match(/learnings\.enabled: true/, AIA::Learnings.unsaved_note)
    assert_nil AIA::Learnings.unsaved_note
  end

  # --- LearningRecorder -------------------------------------------------------------

  def test_a_new_learning_is_saved
    start
    robot.learn('Answer in metric units.')

    assert_equal "# aia learnings (global)\n\n- Answer in metric units.\n", saved
    assert_equal [AIA::LearningStore::Change.new(stored: true, dropped: [], replaced: [])], AIA::LearningRecorder.drain
  end

  def test_a_duplicate_is_not_saved_again
    start
    bot = robot
    bot.learn('use metric units')
    AIA::LearningRecorder.drain
    bot.learn('metric')

    assert_empty AIA::LearningRecorder.drain
    assert_equal ['use metric units'], AIA::Learnings.stored
  end

  def test_nothing_is_saved_in_a_one_shot_run
    start(writable: false)
    robot.learn('x')

    refute File.exist?(File.join(@dir, 'global.md'))
    assert_empty AIA::LearningRecorder.drain
  end

  def test_a_write_error_is_kept_for_the_report
    start
    AIA::Learnings.store.stubs(:add).raises(Errno::EACCES, 'learnings')

    robot.learn('x')

    assert_kind_of Errno::EACCES, AIA::LearningRecorder.drain.first
  end

  def test_a_store_that_will_not_write_is_reported_and_left_alone
    File.binwrite(File.join(@dir, 'global.md'), "- broken \xE9 byte\n".b)
    start

    robot.learn('x')

    error = AIA::LearningRecorder.drain.first
    assert_kind_of AIA::LearningStoreError, error
    assert_equal "- broken \xE9 byte\n".b, File.binread(File.join(@dir, 'global.md'))
  end

  def test_another_store_can_be_put_in_place
    fake = Class.new do
      attr_reader :added

      def initialize = @added = []
      def entries = ['from the other store']
      def add(text) = @added << text
      def unloaded = 0
    end.new
    original = AIA::Learnings.store_builder
    AIA::Learnings.store_builder = ->(_config, _scope) { fake }
    start
    robot.learn('new one')

    assert_same fake, AIA::Learnings.store
    assert_equal ['from the other store'], AIA::Learnings.stored
    assert_equal ['new one'], fake.added
  ensure
    AIA::Learnings.store_builder = original
  end

  def test_without_hides_learnings_only_inside_the_block
    File.write(File.join(@dir, 'global.md'), "- one\n- two\n")
    start

    inside = AIA::Learnings.without(['two']) { AIA::Learnings.stored }

    assert_equal ['one'], inside
    assert_equal %w[one two], AIA::Learnings.stored
  end

  def test_a_file_holding_more_than_max_says_so_once_at_start
    File.write(File.join(@dir, 'global.md'), "- one\n- two\n- three\n")
    cfg = config
    cfg.learnings.max = 2
    AIA::Learnings.start(cfg, writable: true, cwd: @dir, notify: ->(line) { @notes << line })

    assert_equal 'Loaded 2 learnings (scope: global)', @notes.first
    assert_match(/\ANote: .*global\.md holds 1 more than learnings\.max \(2\); the oldest 1 are not loaded/, @notes.last)
    assert_equal 2, @notes.size
  end

  def test_quietly_restores_the_flag
    refute AIA::LearningRecorder.quiet?
    AIA::LearningRecorder.quietly { assert AIA::LearningRecorder.quiet? }
    refute AIA::LearningRecorder.quiet?
  end

  # --- LearningReplay -------------------------------------------------------------------

  def test_replay_teaches_without_saving_again
    File.write(File.join(@dir, 'global.md'), "- one\n")
    start
    before = saved
    crew = AIA::RobotFactory.build_crew(robot)

    AIA::LearningReplay.load(crew)

    assert_equal ['one'], crew.chief.learnings
    assert_equal before, saved
    assert_empty AIA::LearningRecorder.drain
  end

  def test_load_with_nothing_stored_teaches_nothing
    bot = robot
    AIA::LearningReplay.load(bot)

    assert_empty bot.learnings
  end

  def test_capture_and_restore_by_name
    old_chief = robot
    old_chief.learn('kept')
    old_chief.learn('forgotten')
    helper = robot('Helper')
    helper.learn('helper only')
    captured = AIA::LearningReplay.capture(RobotLab.create_network(name: 'x') { task :t, old_chief, depends_on: :none }
                                              .tap { it.add_robot(helper) })
    new_chief = robot

    AIA::LearningReplay.restore(new_chief, captured, except: ['forgotten'])

    assert_equal({ 'Tobor' => %w[kept forgotten], 'Helper' => ['helper only'] }, captured)
    assert_equal ['kept'], new_chief.learnings
    assert_equal({}, AIA::LearningReplay.capture(nil))
  end

  def test_teach_skips_objects_that_cannot_learn
    learner = robot
    AIA::LearningReplay.teach([Object.new, learner], ['x'])

    assert_equal ['x'], learner.learnings
  end

  def test_teach_normalizes_the_text
    learner = robot
    AIA::LearningReplay.teach([learner], ["  one\n\n   \ntwo  ", "   "])

    assert_equal ["one\ntwo"], learner.learnings
  end

  def test_quietly_restores_the_flag_when_the_block_raises
    assert_raises(RuntimeError) { AIA::LearningRecorder.quietly { raise 'boom' } }

    refute_predicate AIA::LearningRecorder, :quiet?
    AIA::LearningRecorder.quietly do
      assert_raises(RuntimeError) { AIA::LearningRecorder.quietly { raise 'inner' } }

      assert_predicate AIA::LearningRecorder, :quiet?, 'an outer quietly stays quiet'
    end
  end
end
