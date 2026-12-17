# frozen_string_literal: true

# lib/aia/directives/learning_directives.rb
#
# /learn, /learnings and /forget: robot_lab's learnings (Robot#learn). A
# robot's learnings are prepended to every message it is sent. With
# learnings.enabled they are also saved (see Learnings, LearningStore) and
# loaded into the robots of later sessions. Output is shown, not sent.

require_relative '../learning_report'
require_relative '../learning_targets'
require_relative '../learning_refresh'
require_relative '../learning_text'

module AIA
  class LearningDirectives < Directive
    state_setting! :learn, :learnings, :forget

    desc "Teach the chief something to keep in mind (added to every message); " \
         "@name or @crew teaches others. Usage: /learn [@name|@crew] TEXT"
    def learn(args, _unused = nil)
      client      = AIA.client
      names, text = LearningTargets.split(args, client)
      text        = LearningText.normalize(text)
      return 'Usage: /learn [@name|@crew] TEXT' if text.empty?

      fresh, known = LearningTargets.resolve(client, names).partition { teach(it, text) }
      [learned_line(text, fresh, known), saved_note].compact.join("\n")
    end

    desc "List the learnings: numbered, per robot, saved or this session only"
    def learnings(_args = [], _unused = nil)
      LearningReport.render(held, saved, footer: storage_line)
    end

    desc "Remove a learning from the robots and the saved learnings. Usage: /forget N  |  /forget all"
    def forget(args, _unused = nil)
      choice  = args.first.to_s.downcase
      catalog = LearningReport.catalog(held, saved)
      texts   = choice == 'all' ? catalog : [pick(catalog, choice)].compact
      return 'Usage: /forget N  |  /forget all  (numbers as shown by /learnings)' if texts.empty? && choice != 'all'
      return 'No learnings to forget.' if texts.empty?

      refresh(texts)
    end

    private

    # Teach +robot+ +text+; true unless a learning it holds already
    # contains the text.
    def teach(robot, text)
      new_to_it = Array(robot.learnings).none? { it.include?(text) }
      robot.learn(text)
      new_to_it
    end

    def learned_line(text, fresh, known)
      learned = LearningReport.learned(text, fresh.map(&:name), known.map(&:name))
      [learned, LearningTargets.stray_mention(text), save_outcome].compact.join(' ')
    end

    # What happened when the learning was written to the store, if it was.
    def save_outcome
      results = LearningRecorder.drain
      LearningReport.save_outcome(results, max: Learnings.store&.max) unless results.empty?
    end

    def saved_note
      Learnings.unsaved_note
    end

    # robot name => learnings, for every robot of the crew.
    def held
      HistoryTransfer.recipients(AIA.client).to_h { [it.name.to_s, Array(it.learnings)] }
    end

    def saved
      Learnings.stored
    end

    def storage_line
      store = Learnings.store
      return "Not saved across sessions (learnings.enabled is false)." unless store

      "Saved in #{store.location} (#{Learnings.scope.label} scope)."
    end

    # The learning numbered +choice+ (from 1), or nil.
    def pick(catalog, choice)
      number = Integer(choice, exception: false)
      number&.positive? ? catalog[number - 1] : nil
    end

    # Remove +texts+ from the store, when this session writes one.
    #
    # @return [String, nil] why they could not be removed
    def unsave(texts)
      store = Learnings.writable_store
      texts.each { store.remove(it) } if store
      nil
    rescue *Learnings.write_errors => e
      e.message
    end

    # Rebuild the crew without +texts+ when a robot holds one of them, then
    # take them out of the store. A failed rebuild changes nothing.
    def refresh(texts)
      holders = held.select { |_name, list| list.intersect?(texts) }.keys
      holders.empty? ? unsave_only(texts) : rebuild_without(texts, holders)
    end

    # Forget +texts+ that only the saved file holds; nothing is forgotten
    # when the file cannot be changed.
    def unsave_only(texts)
      problem = unsave(texts)
      return "#{forgot(texts)}." unless problem

      "Nothing forgotten: #{problem}."
    end

    # Rebuild the crew without +texts+, then take them out of the store.
    def rebuild_without(texts, holders)
      lost = LearningRefresh.new.call(AIA.config, AIA.client, forget: texts).lost
      rebuilt_line(texts, holders) + unsaved_note(texts) + lost_note(lost)
    rescue LearningRefresh::Failed => e
      "Could not forget: #{e.message}; the robots and the saved learnings are unchanged."
    end

    def rebuilt_line(texts, holders)
      "#{forgot(texts)} (held by #{LearningReport.names(holders)}); " \
        "rebuilt the crew without #{texts.one? ? 'it' : 'them'}, conversation kept."
    end

    # "" when +texts+ left the store (or there is none), else why not.
    def unsaved_note(texts)
      problem = unsave(texts)
      problem ? " Still saved: #{problem}." : ''
    end

    def forgot(texts)
      texts.one? ? "Forgot #{LearningReport.quote(texts.first)}" : "Forgot #{texts.size} learnings"
    end

    # One line per recruit that could not be recruited again.
    def lost_note(lost)
      lost.map { "\nCould not recruit #{it} again." }.join
    end
  end
end
