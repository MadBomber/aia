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

module AIA
  class LearningDirectives < Directive
    state_setting! :learn, :learnings, :forget

    desc "Teach the chief something to keep in mind (added to every message); " \
         "@name or @crew teaches others. Usage: /learn [@name|@crew] TEXT"
    def learn(args, _unused = nil)
      names, text = LearningTargets.split(args)
      return 'Usage: /learn [@name|@crew] TEXT' if text.empty?

      found   = LearningTargets.resolve(AIA.client, names)
      unknown = found.unknown
      return unknown_robots(unknown) unless unknown.empty?

      fresh, known = found.robots.partition { teach(it, text) }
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

      unsave(texts)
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

    def unknown_robots(names)
      "Unknown robot: #{names.map { "@#{it}" }.join(', ')}  (available: #{crew_names})"
    end

    def learned_line(text, fresh, known)
      parts = [learned_by(fresh, text), already_known(known)].compact
      [parts.join('; '), save_outcome].compact.join(' ')
    end

    def learned_by(robots, text)
      "Learned by #{robot_names(robots)}: #{LearningReport.quote(text)}" unless robots.empty?
    end

    def already_known(robots)
      "#{robot_names(robots)} already #{robots.one? ? 'knows' : 'know'} that (duplicate)" unless robots.empty?
    end

    def robot_names(robots)
      LearningReport.names(robots.map(&:name))
    end

    # What happened when the learning was written to the store, if it was.
    def save_outcome
      results = LearningRecorder.drain
      return nil if results.empty?

      failure = results.find { it.is_a?(Exception) }
      return "-- not saved: #{failure.message}" if failure

      dropped = results.flat_map(&:dropped)
      return '-- saved.' if dropped.empty?

      "-- saved; learnings.max (#{Learnings.store.max}) reached, dropped the oldest: #{dropped.map { LearningReport.quote(it) }.join(', ')}"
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

      "Saved in #{store.path} (#{Learnings.scope.label} scope)."
    end

    def crew_names
      HistoryTransfer.recipients(AIA.client).map(&:name).join(', ')
    end

    # The learning numbered +choice+ (from 1), or nil.
    def pick(catalog, choice)
      number = Integer(choice, exception: false)
      number&.positive? ? catalog[number - 1] : nil
    end

    # Remove +texts+ from the store, when this session writes one.
    def unsave(texts)
      store = Learnings.writable_store
      texts.each { store.remove(it) } if store
    end

    # Rebuild the crew without +texts+ when a robot holds one of them.
    def refresh(texts)
      holders = held.select { |_name, list| list.intersect?(texts) }.keys
      summary = forgot(texts)
      return "#{summary}." if holders.empty?

      lost = LearningRefresh.new.call(AIA.config, AIA.client, forget: texts).lost
      "#{summary} (held by #{LearningReport.names(holders)}); " \
        "rebuilt the crew without #{texts.one? ? 'it' : 'them'}, conversation kept.#{lost_note(lost)}"
    end

    def forgot(texts)
      texts.one? ? "Forgot #{LearningReport.quote(texts.first)}" : "Forgot #{texts.size} learnings"
    end

    def lost_note(lost)
      lost.empty? ? '' : " Could not recruit #{LearningReport.names(lost)} again."
    end
  end
end
