# frozen_string_literal: true

# test/aia/compaction_fixtures.rb
#
# A conversation for the /compact and /search tests, and real RobotLab
# robots holding it. Building a robot makes no LLM call.

module CompactionFixtures
  # A dozen messages: one early turn off the subject (sourdough), the rest
  # about Ruby hashes, so relevance compression drops the first exchange and
  # condenses the next two.
  CONVERSATION = [
    [:user, 'Tell me about baking sourdough bread with a starter at home'],
    [:assistant, 'Sourdough bread needs an active starter, flour, water and salt, plus a long proof.'],
    [:user, 'How do ruby hashes handle default values for missing keys'],
    [:assistant, 'Ruby hashes return the default value or call the default proc for a missing key.'],
    [:user, 'What about ruby hashes and comparing keys by identity'],
    [:assistant, 'compare_by_identity makes a ruby hash compare keys with equal? instead of eql?.'],
    [:user, 'Show ruby hashes with default procs and transform_values'],
    [:assistant, 'Ruby hashes: Hash.new { |h, k| h[k] = [] } sets a default proc; transform_values maps values.'],
    [:user, 'More on ruby hashes default values please and missing keys'],
    [:assistant, 'A ruby hash default value is shared; a default proc can store a fresh value for each missing key.'],
    [:user, 'And ruby hashes fetch with missing keys raising KeyError'],
    [:assistant, 'Ruby hashes fetch raises KeyError for missing keys unless you give a default value.']
  ].freeze

  # A robot named +name+ whose chat holds a system prompt and +turns+.
  def robot(name = 'Tobor', turns: CONVERSATION)
    RobotLab.build(name: name, model: 'gpt-4o-mini', system_prompt: 'Be brief.').tap do |bot|
      turns.each { |role, content, extra| bot.chat.add_message(fixture_message(role, content, extra)) }
    end
  end

  # A RubyLLM message; +extra+ is the tool calls of an assistant message or
  # the call id of a tool result.
  def fixture_message(role, content, extra = nil)
    return RubyLLM::Message.new(role: role, content: content) unless extra

    key = role == :tool ? :tool_call_id : :tool_calls
    RubyLLM::Message.new(role: role, content: content, key => extra)
  end
end
