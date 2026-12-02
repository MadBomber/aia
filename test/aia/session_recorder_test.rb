# frozen_string_literal: true

# test/aia/session_recorder_test.rb

require_relative '../test_helper'
require_relative 'support/session_doubles'

class SessionRecorderTest < Minitest::Test
  include SessionDoubles

  class Presenter
    attr_reader :lines

    def initialize = @lines = []
    def display_info(text) = @lines << text
  end

  def setup
    super
    AIA::SessionRecorder.current = nil
    @directives = AIA::ContextDirectives.new
  end

  def teardown
    AIA::SessionRecorder.current = nil
    super
  end

  def config_for(dir, name: nil)
    OpenStruct.new(session_name: name, sessions: OpenStruct.new(dir: dir), paths: OpenStruct.new(aia_dir: '/unused'))
  end

  def recorder_in(dir, name: 'work', warn_io: StringIO.new)
    AIA::SessionRecorder.new(name: name, store: AIA::SessionStore.new(dir: dir),
                             checkpoints: -> { @directives }, warn_io: warn_io)
  end

  # --- activate ---

  def test_activate_without_a_session_name_does_nothing
    with_tmpdir do |dir|
      presenter = Presenter.new
      assert_nil AIA::SessionRecorder.activate(config_for(dir), client: build_robot, presenter: presenter)
      assert_nil AIA::SessionRecorder.current
      assert_empty presenter.lines
      assert_empty Dir.children(dir)
    end
  end

  def test_activate_new_session_announces_it_and_writes_nothing_yet
    with_tmpdir do |dir|
      presenter = Presenter.new
      recorder = AIA::SessionRecorder.activate(config_for(dir, name: 'work'), client: build_robot, presenter: presenter)

      assert_same recorder, AIA::SessionRecorder.current
      assert_equal "Started session 'work' (#{File.join(dir, 'work.json')})", presenter.lines.first
      assert_empty Dir.children(dir)
    end
  end

  def test_activate_resumes_a_saved_session
    with_tmpdir do |dir|
      recorder_in(dir).save(build_crew(converse(build_robot)))
      chief = build_robot(system_prompt: 'fresh role')
      presenter = Presenter.new
      AIA::SessionRecorder.activate(config_for(dir, name: 'work'), client: build_crew(chief), presenter: presenter)

      assert_includes presenter.lines.first, "Resumed session 'work': 4 message(s) restored"
      assert_equal 'fresh role', chief.messages.first.content
      assert_equal 5, chief.messages.size
    end
  end

  def test_resume_notes_go_to_stderr_only
    with_tmpdir do |dir|
      recorder_in(dir).save(converse(build_robot(model: 'gpt-4o')))
      presenter = AIA::UIPresenter.new
      out, err = capture_io do
        AIA::SessionRecorder.activate(config_for(dir, name: 'work'), client: build_robot, presenter: presenter)
      end

      assert_empty out
      assert_includes err, "Resumed session 'work'"
      assert_includes err, 'carried the'
    end
  end

  def test_activate_raises_one_line_error_for_a_corrupt_file
    with_tmpdir do |dir|
      File.write(File.join(dir, 'work.json'), 'garbage')
      error = assert_raises(AIA::SessionError) do
        AIA::SessionRecorder.activate(config_for(dir, name: 'work'), client: build_robot, presenter: Presenter.new)
      end
      assert_equal 1, error.message.lines.size
      assert_equal 'garbage', File.read(File.join(dir, 'work.json'))
    end
  end

  def test_resumed_session_keeps_its_created_at
    with_tmpdir do |dir|
      first = recorder_in(dir)
      first.save(build_robot)
      created = AIA::SessionStore.new(dir: dir).load('work')['created_at']
      recorder = AIA::SessionRecorder.activate(config_for(dir, name: 'work'), client: build_robot, presenter: Presenter.new)
      assert_equal created, recorder.snapshot(build_robot)['created_at']
    end
  end

  def test_prepare_a_new_session
    with_tmpdir do |dir|
      recorder, data = AIA::SessionRecorder.prepare('fresh', AIA::SessionStore.new(dir: dir))
      assert_nil data
      assert_equal 'fresh', recorder.name
      assert_equal "Started session 'fresh' (#{File.join(dir, 'fresh.json')})", recorder.start(build_robot, nil)
    end
  end

  def test_prepare_a_saved_session
    with_tmpdir do |dir|
      recorder_in(dir).save(converse(build_robot))
      recorder, data = AIA::SessionRecorder.prepare('work', AIA::SessionStore.new(dir: dir))
      assert_equal 'work', data['name']
      assert_match(/\AResumed session 'work': 4 message/, recorder.start(build_robot, data))
    end
  end

  # --- save / snapshot ---

  def test_save_writes_the_session_document
    with_tmpdir do |dir|
      recorder = recorder_in(dir)
      assert recorder.save(build_crew(converse(build_robot)))
      data = AIA::SessionStore.new(dir: dir).load('work')

      assert_equal 1, data['schema_version']
      assert_equal 'work', data['name']
      assert_equal AIA::VERSION, data['aia_version']
      assert_equal 'Tobor', data['chief']
      assert_equal 4, data['robots']['Tobor']['messages'].size
      refute data['robots']['Tobor']['recruit']
      refute_nil recorder.last_saved_at
    end
  end

  def test_snapshot_marks_crewmates_added_later_as_recruits
    crew = build_crew(build_robot, build_robot(name: 'Ada', system_prompt: 'You review code.'))
    robots = recorder_in('/unused').snapshot(crew)['robots']
    refute robots['Tobor']['recruit']
    assert robots['Ada']['recruit']
    assert_equal 'You review code.', robots['Ada']['system_prompt']
  end

  def test_snapshot_includes_checkpoints
    robot = converse(build_robot)
    AIA.stubs(:client).returns(robot)
    $stdout.stubs(:puts)
    @directives.checkpoint(['before'])
    snapshot = recorder_in('/unused').snapshot(robot)

    assert_equal ['before'], snapshot['checkpoints'].keys
    assert_equal 'before', snapshot['last_checkpoint']
  ensure
    AIA.unstub(:client)
  end

  def test_snapshot_without_directives
    recorder = AIA::SessionRecorder.new(name: 'work', store: AIA::SessionStore.new(dir: '/unused'), checkpoints: -> {})
    snapshot = recorder.snapshot(build_robot)
    assert_equal({}, snapshot['checkpoints'])
    assert_equal 0, snapshot['checkpoint_counter']
  end

  def test_snapshot_keeps_session_learnings_but_not_stored_ones
    robot = build_robot
    AIA::LearningRecorder.quietly { %w[kept-in-store session-only].each { robot.learn(it) } }
    AIA::Learnings.stubs(:stored).returns(['kept-in-store'])
    assert_equal ['session-only'], recorder_in('/unused').snapshot(robot)['robots']['Tobor']['learnings']
  end

  def test_session_learnings_round_trip_without_the_store_or_a_doubled_block
    with_tmpdir do |dir|
      old = build_robot
      AIA::LearningRecorder.quietly { old.learn('Answer in metric units.') }
      old.messages << RubyLLM::Message.new(role: :user, content: "#{AIA::LearningsBlock::HEADER}- Answer in metric units.\n\nHow far?")
      old.messages << RubyLLM::Message.new(role: :assistant, content: '460 km')
      recorder_in(dir).save(old)

      AIA::LearningRecorder.expects(:on_learn).never
      fresh = build_robot
      recorder_in(dir).resume(fresh, AIA::SessionStore.new(dir: dir).load('work'))

      assert_equal ['Answer in metric units.'], fresh.learnings
      assert_equal 'How far?', fresh.messages[1].content
    end
  end

  def test_a_forgotten_learning_does_not_come_back_on_resume
    with_tmpdir do |dir|
      old = build_robot
      old.messages << RubyLLM::Message.new(role: :user, content: "#{AIA::LearningsBlock::HEADER}- Forgotten.\n\nhi")
      recorder_in(dir).save(old)

      fresh = build_robot
      recorder_in(dir).resume(fresh, AIA::SessionStore.new(dir: dir).load('work'))

      assert_empty fresh.learnings
      refute_includes fresh.messages.map(&:content).join, 'Forgotten'
    end
  end

  def test_checkpoint_order_and_pre_compact_round_trip
    with_tmpdir do |dir|
      robot = converse(build_robot)
      AIA.stubs(:client).returns(robot)
      $stdout.stubs(:puts)
      @directives.checkpoint(['first'])
      @directives.save_checkpoint(AIA::ContextCompactor::CHECKPOINT, { 'Tobor' => robot.chat })
      @directives.checkpoint(['second'])
      recorder_in(dir).save(robot)

      @directives = AIA::ContextDirectives.new
      recorder_in(dir).resume(robot, AIA::SessionStore.new(dir: dir).load('work'))

      assert_equal ['first', AIA::ContextCompactor::CHECKPOINT, 'second'], @directives.names_in_saved_order
      assert_equal 'first', @directives.find_previous_checkpoint
    ensure
      AIA.unstub(:client)
    end
  end

  def test_a_robot_that_could_not_be_restored_stays_in_the_file
    with_tmpdir do |dir|
      store = AIA::SessionStore.new(dir: dir)
      spark = { 'model' => 'gpt-4o-mini', 'recruit' => false, 'learnings' => ['Spark rule'], 'messages' => [] }
      recorder_in(dir).save(build_robot)
      data = store.load('work').tap { it['robots']['Spark'] = spark }

      recorder = recorder_in(dir)
      recorder.resume(build_robot, data)
      recorder.instance_variable_set(:@stamp, store.stamp('work'))
      recorder.save(build_robot)

      assert_equal spark, store.load('work')['robots']['Spark']
      assert_equal %w[Spark Tobor], store.load('work')['robots'].keys.sort
    end
  end

  def test_resume_with_an_unreadable_learnings_file_teaches_and_writes_nothing
    with_tmpdir do |dir|
      learnings = File.join(dir, 'learnings')
      FileUtils.mkdir_p(learnings)
      file = File.join(learnings, 'global.md')
      File.binwrite(file, "- stored \xFF\n")
      before = File.binread(file)
      config = AIA::Config.new
      config.learnings.enabled = true
      config.learnings.scope   = 'global'
      config.learnings.dir     = learnings
      RobotLab.stubs(:hooks).returns(RobotLab::HookRegistry.new)
      _out, err = capture_io { AIA::Learnings.start(config, writable: true, cwd: dir, notify: ->(_line) {}) }

      old = build_robot
      AIA::LearningRecorder.quietly { old.learn('session rule') }
      recorder_in(dir).save(old)
      fresh = build_robot
      recorder_in(dir).resume(fresh, AIA::SessionStore.new(dir: dir).load('work'))

      assert_equal ['session rule'], fresh.learnings
      assert_equal before, File.binread(file)
      assert_includes err, 'cannot read'
    ensure
      AIA::Learnings.reset!
      AIA::LearningRecorder.drain
    end
  end

  def test_saving_twice_updates_the_same_file
    with_tmpdir do |dir|
      recorder = recorder_in(dir)
      robot = build_robot
      assert recorder.save(robot)
      converse(robot)
      assert recorder.save(robot)
      assert_equal 4, AIA::SessionStore.new(dir: dir).load('work')['robots']['Tobor']['messages'].size
    end
  end

  def test_failed_save_warns_once_and_returns_false
    with_tmpdir do |dir|
      io = StringIO.new
      recorder = recorder_in(dir, warn_io: io)
      AIA::SessionStore.any_instance.stubs(:save).raises(Errno::ENOSPC)

      refute recorder.save(build_robot)
      refute recorder.save(build_robot)
      assert_equal 1, io.string.lines.size
      assert_includes io.string, "Warning: could not save session 'work'"
    end
  end

  def test_warning_comes_back_after_a_successful_save
    with_tmpdir do |dir|
      io = StringIO.new
      recorder = recorder_in(dir, warn_io: io)
      store = AIA::SessionStore.any_instance
      store.stubs(:save).raises(Errno::ENOSPC).then.returns([0, 1]).then.raises(Errno::ENOSPC)
      3.times { recorder.save(build_robot) }
      assert_equal 2, io.string.lines.size
    end
  end

  def test_save_does_not_overwrite_a_file_another_process_wrote
    with_tmpdir do |dir|
      io = StringIO.new
      recorder = recorder_in(dir, warn_io: io)
      recorder.save(build_robot)
      File.write(File.join(dir, 'work.json'), '{"edited": "elsewhere, and much longer than before"}')

      refute recorder.save(build_robot)
      assert_includes io.string, 'changed on disk'
    end
  end

  def test_new_session_does_not_overwrite_a_file_that_appeared_meanwhile
    with_tmpdir do |dir|
      io = StringIO.new
      recorder = recorder_in(dir, warn_io: io)
      File.write(File.join(dir, 'work.json'), '{}')
      refute recorder.save(build_robot)
      assert_includes io.string, 'already exists'
    end
  end

  def test_name_is_validated
    assert_raises(AIA::SessionError) { recorder_in('/unused', name: '../etc') }
  end
end
