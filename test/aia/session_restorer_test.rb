# frozen_string_literal: true

# test/aia/session_restorer_test.rb

require_relative '../test_helper'
require_relative 'support/session_doubles'

class SessionRestorerTest < Minitest::Test
  include SessionDoubles

  R = AIA::SessionRestorer
  S = AIA::SessionSerializer

  # Stands in for AIA::Crew: builds the recruit and adds it to the crew.
  class FakeRecruiter
    attr_reader :specs

    def initialize(crew, test, error: nil)
      @crew  = crew
      @test  = test
      @error = error
      @specs = []
    end

    def recruit(spec, crew = @crew)
      @specs << spec
      raise 'recruited into another crew' unless crew.equal?(@crew)
      raise @error if @error

      robot = @test.build_robot(name: spec[:name], model: spec[:model], system_prompt: spec[:system_prompt])
      @crew.add_robot(robot)
      robot
    end
  end

  def saved_session(robots)
    { 'robots' => robots }
  end

  def entry(model: 'gpt-4o-mini', provider: nil, recruit: false, messages: S.conversation_to_a(tool_conversation),
            system_prompt: nil)
    { 'model' => model, 'provider' => provider, 'recruit' => recruit,
      'messages' => messages, 'system_prompt' => system_prompt }.compact
  end

  # --- robots_of / roster_names ---

  def test_robots_of_a_lone_robot
    robot = build_robot
    assert_equal({ 'Tobor' => robot }, R.robots_of(robot))
    assert_equal ['Tobor'], R.roster_names(robot)
  end

  def test_robots_of_a_crew_and_its_roster
    chief = build_robot
    ada   = build_robot(name: 'Ada')
    crew  = build_crew(chief, ada)
    assert_equal %w[Tobor Ada], R.robots_of(crew).keys
    assert_equal ['Tobor'], R.roster_names(crew)
  end

  # --- restore ---

  def test_restore_keeps_the_fresh_system_prompt_and_all_saved_traffic
    chief = build_robot(system_prompt: 'current role')
    result = R.restore(build_crew(chief), saved_session('Tobor' => entry))

    assert_equal 4, result.restored
    assert_empty result.notes
    assert_equal %i[system user assistant tool assistant], chief.messages.map(&:role)
    assert_equal 'current role', chief.messages.first.content
    assert_equal 'call_1', chief.messages[3].tool_call_id
    assert chief.messages[2].tool_call?
  end

  def test_restore_after_model_change_keeps_text_turns_and_notes_it
    chief = build_robot(model: 'gpt-4o')
    result = R.restore(chief, saved_session('Tobor' => entry(model: 'claude-sonnet-4')))

    assert_equal 2, result.restored
    assert_equal %i[system user assistant], chief.messages.map(&:role)
    assert_equal 1, result.notes.size
    assert_includes result.notes.first, 'saved on claude-sonnet-4 and now runs gpt-4o'
    assert_includes result.notes.first, 'carried the 2 earlier messages over as alternating text turns.'
  end

  def test_restore_strips_the_saved_learnings_block
    block = "#{AIA::LearningsBlock::HEADER}- Forgotten rule.\n\n"
    saved = [{ 'role' => 'user', 'content' => "#{block}hi" }, { 'role' => 'assistant', 'content' => 'hello' }]
    chief = build_robot
    R.restore(chief, saved_session('Tobor' => entry(messages: saved)))
    assert_equal 'hi', chief.messages[1].content
  end

  def test_restore_teaches_session_learnings_quietly_without_duplicates
    chief = build_robot
    AIA::LearningRecorder.quietly { chief.learn('stored rule') }
    AIA::LearningRecorder.expects(:on_learn).never
    R.restore(chief, saved_session('Tobor' => entry.merge('learnings' => ['session rule', 'stored rule'])))
    assert_equal ['stored rule', 'session rule'], chief.learnings
  end

  def test_restore_leaves_the_current_guards_alone
    chief = build_robot
    config = chief.config.to_h
    R.restore(chief, saved_session('Tobor' => entry.merge('robot' => { 'max_tool_rounds' => 1 })))
    assert_equal config, chief.config.to_h
  end

  def test_robots_of_leaves_out_throwaway_robots
    crew = build_crew(build_robot, build_robot(name: AIA::CompactionSummarizer::NAME))
    assert_equal ['Tobor'], R.robots_of(crew).keys
  end

  def test_model_changed_compares_provider_only_when_both_known
    robot = build_robot
    refute R.model_changed?(entry, robot)
    refute R.model_changed?(entry(provider: 'openai'), robot)
    robot.stubs(:provider).returns('openrouter')
    assert R.model_changed?(entry(provider: 'openai'), robot)
    refute R.model_changed?(entry(provider: 'openrouter'), robot)
  end

  def test_restore_skips_a_roster_robot_that_is_not_in_this_session
    chief = build_robot
    result = R.restore(chief, saved_session('Tobor' => entry, 'Spark' => entry))

    assert_equal 4, result.restored
    assert_equal 1, result.notes.size
    assert_includes result.notes.first, 'saved robot Spark is not in this session'
  end

  def test_restore_recruits_a_saved_crewmate_through_the_recruiter
    chief = build_robot
    crew  = build_crew(chief)
    recruiter = FakeRecruiter.new(crew, self)
    data = saved_session('Tobor' => entry, 'Ada' => entry(recruit: true, system_prompt: 'You review code.'))

    result = R.restore(crew, data, recruiter: recruiter)

    assert_equal 8, result.restored
    assert_equal [{ name: 'Ada', model: 'gpt-4o-mini', provider: nil, system_prompt: 'You review code.' }], recruiter.specs
    ada = crew.robots['Ada']
    assert_equal 'You review code.', ada.messages.first.content
    assert_equal 5, ada.messages.size
  end

  def test_restore_notes_a_recruit_that_cannot_be_recruited
    crew = build_crew(build_robot)
    recruiter = FakeRecruiter.new(crew, self, error: AIA::CrewError.new('Skill missing.'))
    result = R.restore(crew, saved_session('Ada' => entry(recruit: true)), recruiter: recruiter)

    assert_equal 0, result.restored
    assert_includes result.notes.first, 'could not restore crewmate Ada (kept in the session file): Skill missing.'
    assert_equal ['Ada'], result.kept.keys
  end

  def test_restore_keeps_the_entry_of_a_robot_not_in_this_session
    result = R.restore(build_robot, saved_session('Tobor' => entry, 'Spark' => entry))
    assert_equal({ 'Spark' => entry }, result.kept)
  end

  def test_restore_teaches_normalized_learnings_once
    chief = build_robot
    AIA::LearningRecorder.quietly { chief.learn("Use metric.") }
    R.restore(chief, saved_session('Tobor' => entry.merge('learnings' => ["Use metric.\n\n", "Two\n\nlines", ''])))
    assert_equal ['Use metric.', "Two\nlines"], chief.learnings
  end

  def test_restore_with_no_robots_saved
    result = R.restore(build_robot, {})
    assert_equal 0, result.restored
  end

  # --- restore_checkpoints ---

  def checkpoints_data(model: 'gpt-4o-mini')
    store = { 'cp' => { messages: { 'Tobor' => tool_conversation }, position: 4,
                        created_at: Time.now, topic_preview: 'list the files' } }
    {
      'robots' => { 'Tobor' => entry(model: model) },
      'checkpoints' => AIA::SessionCheckpoints.to_h(store),
      'checkpoint_counter' => 3,
      'last_checkpoint' => 'cp'
    }
  end

  def test_restore_checkpoints_fills_the_directive
    directives = AIA::ContextDirectives.new
    chief = build_robot
    R.restore_checkpoints(directives, checkpoints_data, chief)

    assert_equal ['cp'], directives.checkpoint_store.keys
    assert_equal 5, directives.checkpoint_store['cp'][:position]
    assert_equal 3, directives.checkpoint_counter
    assert_equal 'cp', directives.last_checkpoint_name
  end

  def test_restore_checkpoints_renumbers_in_saved_order
    directives = AIA::ContextDirectives.new
    data = checkpoints_data
    first = data['checkpoints']['cp']
    data['checkpoints'] = { 'later' => first.merge('sequence' => 9), 'pre-compact' => first.merge('sequence' => 4),
                            'cp' => first.merge('sequence' => nil) }
    R.restore_checkpoints(directives, data, build_robot)

    assert_equal %w[cp pre-compact later], directives.names_in_saved_order
    assert_equal([1, 2, 3], directives.checkpoint_store.values.map { it[:sequence] })
    assert_equal 3, directives.checkpoint_sequence
  end

  def test_a_checkpoint_made_after_resume_comes_last
    directives = AIA::ContextDirectives.new
    robot = build_robot
    R.restore_checkpoints(directives, checkpoints_data, robot)
    AIA.stubs(:client).returns(robot)
    $stdout.stubs(:puts)
    directives.checkpoint(['next'])
    assert_equal %w[cp next], directives.names_in_saved_order
  ensure
    AIA.unstub(:client)
  end

  def test_restore_checkpoints_after_model_change_keeps_text_only
    directives = AIA::ContextDirectives.new
    R.restore_checkpoints(directives, checkpoints_data(model: 'claude-sonnet-4'), build_robot)
    assert_equal 3, directives.checkpoint_store['cp'][:position]
  end

  def test_restore_checkpoints_drops_a_last_name_that_no_longer_exists
    directives = AIA::ContextDirectives.new
    R.restore_checkpoints(directives, checkpoints_data, build_robot(name: 'Other'))
    assert_empty directives.checkpoint_store
    assert_nil directives.last_checkpoint_name
  end

  def test_restore_checkpoints_without_directives_only_numbers_them
    assert_equal({ 'cp' => 1 }, R.restore_checkpoints(nil, checkpoints_data, build_robot))
  end

  def test_restore_checkpoints_counts_checkpoints_of_robots_not_restored
    directives = AIA::ContextDirectives.new
    data = checkpoints_data
    first = data['checkpoints']['cp']
    data['checkpoints'] = { 'cp' => first.merge('sequence' => 1),
                            'gone' => first.merge('sequence' => 2, 'messages' => { 'Ada' => [] }),
                            'last' => first.merge('sequence' => 3) }
    numbers = R.restore_checkpoints(directives, data, build_robot)

    assert_equal({ 'cp' => 1, 'gone' => 2, 'last' => 3 }, numbers)
    assert_equal({ 'cp' => 1, 'last' => 3 }, directives.checkpoint_store.transform_values { it[:sequence] })
    assert_equal 3, directives.checkpoint_sequence
  end

  def test_a_model_change_names_a_trailing_unanswered_question
    hashes = S.conversation_to_a([RubyLLM::Message.new(role: :user, content: 'q1'),
                                  RubyLLM::Message.new(role: :assistant, content: 'a1'),
                                  RubyLLM::Message.new(role: :user, content: 'still open?')])
    result = R.restore(build_robot(model: 'gpt-4o'), saved_session('Tobor' => entry(model: 'claude-sonnet-4', messages: hashes)))
    assert_includes result.notes.first, 'carried the 2 earlier messages over as alternating text turns.'
    assert_includes result.notes.first, 'not carried over: "still open?"'
  end

  # --- review fixes ---

  def test_a_recruit_failing_with_a_non_aia_error_is_noted_and_kept
    crew = build_crew(build_robot)
    error = RubyLLM::ModelNotFoundError.new("Unknown model: gone-model\nmore detail")
    recruiter = FakeRecruiter.new(crew, self, error: error)
    result = R.restore(crew, saved_session('Tobor' => entry, 'Ada' => entry(recruit: true)), recruiter: recruiter)

    assert_equal 4, result.restored
    assert_equal ['Ada'], result.kept.keys
    assert_equal ['Note: could not restore crewmate Ada (kept in the session file): Unknown model: gone-model'], result.notes
  end

  def test_a_dangling_tool_call_is_repaired_with_a_note
    chief = build_robot
    dangling = S.conversation_to_a(tool_conversation.first(2)) # the call never got a result
    result = R.restore(chief, saved_session('Tobor' => entry(messages: dangling)))

    assert_equal %i[system], chief.messages.map(&:role)
    assert_equal 0, result.restored
    assert_equal ["Note: Tobor's saved conversation ended in an unfinished tool round; that last request was dropped."],
                 result.notes
  end

  def test_a_complete_conversation_is_not_repaired
    result = R.restore(build_robot, saved_session('Tobor' => entry))
    assert_empty result.notes
  end

  def test_a_model_change_carries_alternating_turns
    hashes = S.conversation_to_a([RubyLLM::Message.new(role: :user, content: 'q1'), *tool_conversation])
    chief  = build_robot(model: 'gpt-4o')
    result = R.restore(chief, saved_session('Tobor' => entry(model: 'claude-sonnet-4', messages: hashes)))

    assert_equal %i[system user assistant], chief.messages.map(&:role)
    assert_equal 'list the files', chief.messages[1].content
    assert_includes result.notes.first, 'carried the 2 earlier messages over as alternating text turns.'
  end

  def test_throwaway_robots_are_named_by_their_owners
    assert_equal [AIA::CompactionSummarizer::NAME, AIA::PromptDecomposer::PROBE_NAME], R::THROWAWAY_NAMES
    assert_equal 'decompose-probe', AIA::PromptDecomposer::PROBE_NAME
  end

  def test_a_restored_robot_accepts_a_new_request
    chief = build_robot
    dangling = S.conversation_to_a(tool_conversation + tool_conversation.first(2))
    R.restore(chief, saved_session('Tobor' => entry(messages: dangling)))
    RubyLLM::Provider.any_instance.stubs(:ensure_configured!)
    RubyLLM::Provider.any_instance.stubs(:complete).returns(RubyLLM::Message.new(role: :assistant, content: 'Sure.'))

    reply = chief.run('and the next one?', mcp: :none, tools: :none)

    assert_equal 'Sure.', reply.respond_to?(:reply) ? reply.reply.to_s : reply.to_s
    assert_equal %i[system user assistant tool assistant user assistant], chief.messages.map(&:role)
  end
end
