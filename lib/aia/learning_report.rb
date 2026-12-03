# frozen_string_literal: true

# lib/aia/learning_report.rb
#
# The text of /learnings and the numbering /forget uses. Every distinct
# learning gets one number: those the robots hold, in the order first met,
# then any saved ones no robot holds (a file edited by hand mid-session).
# With one robot holding learnings the list is flat; with more it is shown
# per robot, a learning keeping its number under each robot that has it.
# Each line says whether the learning is saved on disk or held for this
# session only.

module AIA
  module LearningReport
    PREVIEW = 60
    EMPTY   = 'No learnings yet. Teach one with /learn TEXT.'

    module_function

    # The distinct learnings, numbered from 1 in this order.
    #
    # @param held [Hash{String => Array<String>}] robot name => its learnings
    # @param saved [Array<String>] the stored learnings
    # @return [Array<String>]
    def catalog(held, saved)
      (held.values.flatten + saved).uniq
    end

    # /learnings output.
    #
    # @param held [Hash{String => Array<String>}] robot name => its learnings
    # @param saved [Array<String>] the stored learnings
    # @param footer [String, nil] a closing line (where they are saved, or why not)
    # @return [String]
    def render(held, saved, footer: nil)
      held  = held.reject { |_name, list| list.empty? }
      known = catalog(held, saved)
      body  = known.empty? ? [EMPTY] : listing(held, saved, known)
      [*body, footer].compact.join("\n")
    end

    # The numbered lines: flat for one robot, per robot for more, then the
    # saved learnings no robot holds.
    def listing(held, saved, known)
      line  = numbering(known, saved)
      lines = held.size == 1 ? flat(held, line) : grouped(held, line)
      lines + unheld(saved - held.values.flatten, line)
    end

    # A callable turning a learning into its numbered line.
    def numbering(known, saved)
      ->(text) { item(known.index(text) + 1, text, saved.include?(text)) }
    end

    def flat(held, line)
      name, list = held.first
      ["Learnings (#{name}):", *indented(list, line)]
    end

    def grouped(held, line)
      held.flat_map { |name, list| ["#{name}:", *indented(list, line)] }.unshift('Learnings:')
    end

    def unheld(texts, line)
      texts.empty? ? [] : ['Saved, not loaded into any robot:', *indented(texts, line)]
    end

    def indented(texts, line)
      texts.map { "  #{line.call(it)}" }
    end

    # "Learned by A and B: \"text\"; C already knows that (duplicate)".
    #
    # @param text [String]
    # @param fresh [Array<String>] the robots that learned it
    # @param known [Array<String>] the robots that already held it
    # @return [String]
    def learned(text, fresh, known)
      parts = [("Learned by #{names(fresh)}: #{quote(text)}" unless fresh.empty?),
               ("#{names(known)} already #{known.one? ? 'knows' : 'know'} that (duplicate)" unless known.empty?)]
      parts.compact.join('; ')
    end

    # /learn's report of the store writes in +results+ (LearningRecorder):
    # "-- not saved: why", "-- already saved.", or "-- saved." naming the
    # entries it replaced and those learnings.max dropped. With @crew each
    # robot that learned it reports a write; the store keeps it once.
    #
    # @param results [Array<LearningStore::Change, Exception>]
    # @param max [Integer, nil] learnings.max
    # @return [String]
    def save_outcome(results, max:)
      failure = results.find { it.is_a?(Exception) }
      return "-- not saved: #{failure.message}" if failure

      changes = results.select(&:stored)
      changes.empty? ? '-- already saved.' : saved(changes, max)
    end

    def saved(changes, max)
      parts = [listed('replacing', changes.flat_map(&:replaced)),
               listed("learnings.max (#{max}) reached, dropped the oldest:", changes.flat_map(&:dropped))]
      "#{['-- saved', *parts.compact].join('; ')}."
    end

    # "LABEL \"a\", \"b\"", or nil without +texts+.
    def listed(label, texts)
      "#{label} #{texts.map { quote(it) }.join(', ')}" unless texts.empty?
    end

    # One numbered entry; continuation lines are indented under the text.
    def item(number, text, saved)
      tag = saved ? 'saved' : 'this session only'
      "#{number}. #{text.gsub("\n", "\n      ")}  [#{tag}]"
    end

    # +text+ on one line, shortened to PREVIEW characters, in quotes.
    #
    # @param text [String]
    # @return [String]
    def quote(text)
      flat = text.to_s.gsub(/\s+/, ' ').strip
      flat = "#{flat[0, PREVIEW - 3]}..." if flat.length > PREVIEW
      "\"#{flat}\""
    end

    # "Tobor", "Tobor and Alice", "Tobor, Alice and Bob".
    #
    # @param names [Array<String>]
    # @return [String]
    def names(names)
      return names.join if names.size < 2

      "#{names[0..-2].join(', ')} and #{names.last}"
    end
  end
end
