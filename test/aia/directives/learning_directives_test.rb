# frozen_string_literal: true

# test/aia/directives/learning_directives_test.rb
#
# /learn, /learnings and /forget against a real crew (RobotLab robots; no
# LLM call is made). RobotLab.hooks is stubbed with a private registry and
# learnings are saved in a temporary directory.

require_relative '../../test_helper'
require 'tmpdir'
require_relative '../../../lib/aia'

class LearningDirectivesTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir('learning_directives')
    @config = AIA::Config.new
    @config.models = AIA::Config::TO_MODEL_SPECS.call(['gpt-4o-mini'])
    @config.flags.no_mcp = true
    @config.loaded_tools = []
    @config.paths.aia_dir = @dir
    AIA.stubs(:config).returns(@config)
    AIA.stubs(:mcp_manager).returns(nil)
    AIA::ToolLoader.stubs(:filtered_tools).returns([])
    AIA::ToolLoader.stubs(:cached_tools).returns([])
    RobotLab.stubs(:hooks).returns(RobotLab::HookRegistry.new)
    AIA::Learnings.reset!
    AIA::LearningRecorder.drain
    @directives = AIA::LearningDirectives.new
  end

  def teardown
    AIA::Learnings.reset!
    AIA::LearningRecorder.drain
    AIA.client = nil
    FileUtils.rm_rf(@dir)
  end

  def start(enabled: true, max: 20)
    @config.learnings.enabled = enabled
    @config.learnings.max = max
    AIA::Learnings.start(@config, writable: true, notify: ->(_line) {})
    AIA.client = AIA::RobotFactory.build(@config)
  end

  def chief = AIA.client.chief

  def learn(line) = @directives.learn(line.split)

  def saved = AIA::Learnings.stored

  # Put +bytes+ in the learnings file, as a hand edit would.
  def on_disk(bytes)
    path = AIA::Learnings.store.path
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, bytes)
  end

  def test_the_directives_are_registered_and_shown_not_sent
    PM.reset_directives!
    processor = AIA::DirectiveProcessor.new

    %w[/learn /learnings /forget].each do |name|
      assert processor.directive?("#{name} x"), name
      assert processor.state_setting?("#{name} x"), name
    end
  end

  # --- /learn ------------------------------------------------------------------

  def test_learn_teaches_the_chief_and_saves_it
    start

    assert_equal 'Learned by Tobor: "Answer in metric units." -- saved.', learn('Answer in metric units.')
    assert_equal ['Answer in metric units.'], chief.learnings
    assert_equal ['Answer in metric units.'], saved
  end

  def test_learn_says_when_it_is_a_duplicate
    start
    learn('always use metric units')

    assert_equal 'Tobor already knows that (duplicate)', learn('metric')
    assert_equal ['always use metric units'], chief.learnings
  end

  def test_learn_reports_the_oldest_dropped_at_max
    start(max: 1)
    learn('one')

    assert_equal 'Learned by Tobor: "two" -- saved; learnings.max (1) reached, dropped the oldest: "one".', learn('two')
    assert_equal ['two'], saved
  end

  def test_learn_reports_a_failed_save
    start
    AIA::Learnings.store.stubs(:add).raises(Errno::EACCES, 'learnings')

    assert_match(/\ALearned by Tobor: "x" -- not saved: Permission denied/, learn('x'))
  end

  def test_learn_with_learnings_disabled_notes_once_that_it_is_not_saved
    start(enabled: false)

    first = learn('one')
    second = learn('two')

    assert_equal "Learned by Tobor: \"one\"\n#{AIA::LearningSettings::DISABLED_NOTE}", first
    assert_equal 'Learned by Tobor: "two"', second
    assert_equal %w[one two], chief.learnings
    assert_empty Dir.children(@dir)
  end

  def test_learn_at_a_crew_member_and_at_the_crew
    start
    helper = AIA::Crew.recruit(name: 'helper')

    assert_equal 'Learned by helper: "reviews Ruby" -- saved.', learn('@Helper reviews Ruby')
    assert_empty chief.learnings
    assert_equal ['reviews Ruby'], helper.learnings
  end

  def test_learn_at_the_crew_names_who_already_knew
    start
    AIA::Crew.recruit(name: 'helper')
    learn('@helper always be brief')

    assert_equal 'Learned by Tobor: "be brief"; helper already knows that (duplicate) -- already saved.',
                 learn('@crew be brief')
  end

  def test_learn_does_not_say_saved_when_the_store_already_holds_it
    start
    on_disk("- be brief\n")

    assert_equal 'Learned by Tobor: "be brief" -- already saved.', learn('be brief')
  end

  def test_learn_names_the_saved_learnings_it_replaces
    start
    learn('metric')

    assert_equal 'Learned by Tobor: "always use metric units" -- saved; replacing "metric".', learn('always use metric units')
    assert_equal ['always use metric units'], saved
  end

  def test_learn_does_not_save_over_a_file_it_cannot_read
    start
    on_disk("- broken \xE9 byte\n".b)

    assert_match(/\ALearned by Tobor: "x" -- not saved: cannot read .*global\.md \(invalid UTF-8\)\z/, learn('x'))
    assert_equal "- broken \xE9 byte\n".b, File.binread(AIA::Learnings.store.path)
  end

  def test_learn_at_the_crew_teaches_everyone
    start
    helper = AIA::Crew.recruit(name: 'helper')

    assert_equal 'Learned by Tobor and helper: "be brief" -- saved.', learn('@crew be brief')
    assert_equal ['be brief'], helper.learnings
    assert_equal ['be brief'], saved
  end

  def test_an_unknown_at_word_is_part_of_the_text
    start
    helper = AIA::Crew.recruit(name: 'helper')

    assert_equal 'Learned by Tobor: "@param tags are required" (no robot named @param; taught as text) -- saved.',
                 learn('@param tags are required')
    assert_equal 'Learned by helper: "@nobody is a word here" (no robot named @nobody; taught as text) -- saved.',
                 learn('@helper @nobody is a word here')
    assert_equal ['@param tags are required'], chief.learnings
    assert_equal ['@nobody is a word here'], helper.learnings
  end

  def test_learn_without_text_shows_usage
    start

    assert_equal 'Usage: /learn [@name|@crew] TEXT', learn('@crew')
  end

  # --- /learnings --------------------------------------------------------------

  def test_learnings_when_there_are_none
    start(enabled: false)

    assert_equal "No learnings yet. Teach one with /learn TEXT.\nNot saved across sessions (learnings.enabled is false).",
                 @directives.learnings
  end

  def test_learnings_for_one_robot
    start
    learn('saved one')
    AIA::LearningReplay.teach([chief], ['session only'])

    assert_equal <<~TEXT.chomp, @directives.learnings
      Learnings (Tobor):
        1. saved one  [saved]
        2. session only  [this session only]
      Saved in #{AIA::Learnings.store.path} (global scope).
    TEXT
  end

  def test_learnings_per_robot_share_numbers
    start
    helper = AIA::Crew.recruit(name: 'helper')
    learn('@crew shared')
    learn('@helper only helper')
    File.write(AIA::Learnings.store.path, "- shared\n- only helper\n- edited in by hand\n")

    assert_equal <<~TEXT.chomp, @directives.learnings
      Learnings:
      Tobor:
        1. shared  [saved]
      helper:
        1. shared  [saved]
        2. only helper  [saved]
      Saved, not loaded into any robot:
        3. edited in by hand  [saved]
      Saved in #{AIA::Learnings.store.path} (global scope).
    TEXT
    assert helper
  end

  # --- /forget -----------------------------------------------------------------

  def test_forget_rebuilds_the_crew_without_it_and_keeps_the_conversation
    start
    learn('keep me')
    learn('drop me')
    chief.chat.add_message(role: :user, content: 'earlier question')
    chief.chat.add_message(role: :assistant, content: 'earlier answer')
    old_client = AIA.client

    result = @directives.forget(['2'])

    assert_equal 'Forgot "drop me" (held by Tobor); rebuilt the crew without it, conversation kept.', result
    refute_same old_client, AIA.client
    assert_equal ['keep me'], chief.learnings
    assert_equal ['keep me'], saved
    assert_equal(['earlier question', 'earlier answer'],
                 chief.messages.reject { it.role == :system }.map { it.content.to_s })
  end

  def test_forget_brings_recruits_back_with_their_learnings
    start(enabled: false)
    helper = AIA::Crew.recruit(name: 'helper', system_prompt: 'You review Ruby.')
    learn('@helper prefers rspec')
    learn('@crew drop me')
    helper.chat.add_message(role: :user, content: 'hi helper')

    @directives.forget(['1']) # Tobor: 1. drop me; helper: 2. prefers rspec, 1. drop me

    again = AIA.client.crew.find { it.name == 'helper' }
    refute_same helper, again
    assert_equal ['prefers rspec'], again.learnings
    assert_equal 'You review Ruby.', again.system_prompt
    assert_includes again.messages.map { it.content.to_s }, 'hi helper'
    assert_empty chief.learnings
  end

  def test_forget_all
    start
    learn('one')
    learn('two')

    assert_equal 'Forgot 2 learnings (held by Tobor); rebuilt the crew without them, conversation kept.',
                 @directives.forget(['all'])
    assert_empty chief.learnings
    assert_empty saved
  end

  def test_forget_a_saved_learning_no_robot_holds_needs_no_rebuild
    start
    FileUtils.mkdir_p(File.dirname(AIA::Learnings.store.path))
    File.write(AIA::Learnings.store.path, "- on disk only\n")
    client = AIA.client

    assert_equal 'Forgot "on disk only".', @directives.forget(['1'])
    assert_same client, AIA.client
    assert_empty saved
  end

  def test_forget_when_the_rebuild_fails_changes_nothing
    start
    learn('keep me')
    learn('drop me')
    client = AIA.client
    AIA::RobotFactory.stubs(:rebuild).raises(RuntimeError, 'no model')

    assert_equal 'Could not forget: rebuilding the crew failed (no model); the robots and the saved learnings are unchanged.',
                 @directives.forget(['2'])
    assert_same client, AIA.client
    assert_equal ['keep me', 'drop me'], chief.learnings
    assert_equal ['keep me', 'drop me'], saved
  end

  def test_forget_says_when_the_saved_file_cannot_be_changed
    start
    learn('drop me')
    AIA::Learnings.store.stubs(:remove).raises(AIA::LearningStoreError, 'cannot read x.md (denied)')

    assert_equal 'Forgot "drop me" (held by Tobor); rebuilt the crew without it, conversation kept. ' \
                 'Still saved: cannot read x.md (denied).', @directives.forget(['1'])
    assert_empty chief.learnings
  end

  def test_forget_names_each_recruit_that_cannot_come_back
    start(enabled: false)
    AIA::Crew.recruit(name: 'helper')
    learn('@crew drop me')
    AIA::Crew.stubs(:recruit).raises(RuntimeError, 'model gone')

    assert_equal "Forgot \"drop me\" (held by Tobor and helper); rebuilt the crew without it, conversation kept.\n" \
                 'Could not recruit helper (model gone) again.', @directives.forget(['1'])
    assert_equal ['Tobor'], AIA.client.crew.map(&:name)
  end

  def test_forget_a_file_only_learning_that_cannot_be_removed_says_nothing_was_forgotten
    start
    on_disk("- on disk only\n")
    AIA::Learnings.store.stubs(:remove).raises(AIA::LearningStoreError, 'cannot read x.md (denied)')

    assert_equal 'Nothing forgotten: cannot read x.md (denied).', @directives.forget(['1'])
  end

  def test_forget_with_a_bad_number_shows_usage
    start
    learn('one')

    %w[0 2 x].each do |arg|
      assert_match(%r{\AUsage: /forget N}, @directives.forget([arg]), arg)
    end
    assert_match(/\AUsage/, @directives.forget([]))
  end

  def test_forget_all_with_nothing_learned
    start

    assert_equal 'No learnings to forget.', @directives.forget(['all'])
  end
end
