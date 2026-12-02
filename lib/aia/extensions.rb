# frozen_string_literal: true

# lib/aia/extensions.rb
#
# The optional robot_lab extension gems aia can use. None of them is an aia
# dependency: each is required only when a setting asks for it, never when
# aia boots. A gem announces itself with RobotLab.register_extension when
# it loads, so "loaded" means RobotLab.extension_loaded? says so.
#
#   robot_lab-audit           audit.db: PATH          (AuditLog)
#   robot_lab-document_store  /index, /recall,        (DocumentIndex,
#                             skills.mode: auto        SkillsAuto)
#   robot_lab-durable         memory.durable: true    (DurableMemory)
#   robot_lab-sandbox         sandbox.enabled: true   (SandboxSetting)
#
# A setting that needs a gem that is not installed gets one line on stderr
# naming the gem and how to install it (once per gem); the caller decides
# whether aia goes on without it. The integrations aia turned on are listed
# in the chat banner's Libs row.
#
# The require, the detection and the note are lambdas so tests can stand in
# for an installed or a missing gem.

require_relative 'narration'

module AIA
  # :reek:DataClump -- key, setting and outcome are the three facts of one
  # missing-gem line, passed from require! through problem to missing_line.
  module Extensions
    # One optional gem: its name, what to require, and the name it
    # registers with RobotLab.register_extension.
    OptionalGem = Data.define(:name, :require_path, :extension)

    # Each gem's require path is its name with '/' for '-', and it registers
    # itself under its TABLE key.
    TABLE = {
      audit:          'robot_lab-audit',
      document_store: 'robot_lab-document_store',
      durable:        'robot_lab-durable',
      sandbox:        'robot_lab-sandbox'
    }.to_h { |key, name| [key, OptionalGem.new(name:, require_path: name.tr('-', '/'), extension: key)] }.freeze

    class << self
      # @return [#call] (require_path) -> loads it, raising LoadError when it can't
      attr_accessor :loader

      # @return [#call] (extension) -> whether RobotLab has it registered
      attr_accessor :detector

      # @return [#call] (line) -> shows a one-line note
      attr_accessor :notifier

      # Back to the real require, detection and stderr note; nothing active.
      def reset!
        @loader   = ->(path) { require path }
        @detector = ->(extension) { RobotLab.extension_loaded?(extension) }
        @notifier = ->(line) { NarrationOutput.note(line) }
        @active   = []
        @noted    = Set.new
      end

      # @param key [Symbol] a TABLE key
      # @return [OptionalGem]
      def entry(key)
        TABLE.fetch(key)
      end

      # Whether the gem is loaded already.
      #
      # @param key [Symbol]
      def loaded?(key)
        detector.call(entry(key).extension) ? true : false
      end

      # Whether the gem is loaded, loading it if it is installed. Says nothing.
      #
      # @param key [Symbol]
      def available?(key)
        load_error(key).nil?
      end

      # Load the gem a setting needs. When it cannot be loaded, say so once:
      # which setting needs which gem, how to install it, and +outcome+
      # (what aia does instead).
      #
      # @param key [Symbol]
      # @param setting [String] what asked for it ("audit.db", "/index")
      # @param outcome [String] e.g. "Continuing without the audit log."
      # @return [Boolean] whether the gem is loaded
      def require!(key, setting:, outcome:) # rubocop:disable Naming/PredicateMethod -- loads the gem; the Boolean says whether it did
        line = problem(key, setting:, outcome:)
        return true unless line

        note_missing(key, line)
        false
      end

      # Load the gem a setting needs: the line saying it could not be
      # loaded, or nil when it is loaded. Says nothing itself.
      #
      # @param key [Symbol]
      # @param setting [String]
      # @param outcome [String]
      # @return [String, nil]
      def problem(key, setting:, outcome:)
        error = load_error(key)
        error && missing_line(key, setting, outcome, error)
      end

      # The line for a gem +setting+ needs that could not be loaded.
      #
      # @param key [Symbol]
      # @param setting [String]
      # @param outcome [String]
      # @param error [LoadError]
      # @return [String]
      def missing_line(key, setting, outcome, error)
        name   = entry(key).name
        reason = error.message.include?(entry(key).require_path) ? '' : " (#{error.message})"
        "#{setting} needs the #{name} gem, which could not be loaded#{reason}: " \
          "gem install #{name}#{bundler_hint(name)}. #{outcome}"
      end

      # Under Bundler only the Gemfile's gems load, so say where to add it.
      #
      # @param name [String]
      # @param gemfile [String, nil] the active Gemfile; nil outside Bundler
      # @return [String]
      def bundler_hint(name, gemfile = ENV.fetch('BUNDLE_GEMFILE', nil))
        return '' if gemfile.to_s.empty?

        " (aia runs under Bundler: add gem '#{name}' to #{gemfile})"
      end

      # Record that aia turned an integration on.
      #
      # @param key [Symbol]
      def activate(key)
        @active << key unless @active.include?(key)
      end

      # @return [Array<Symbol>] the integrations aia turned on, in order
      def active
        @active.dup
      end

      # @param key [Symbol]
      def active?(key)
        @active.include?(key)
      end

      # "robot_lab-audit v0.6.1" for each active integration.
      #
      # @param specs [Hash{String => Gem::Specification}]
      # @return [Array<String>]
      def labels(specs = Gem.loaded_specs)
        @active.map do |key|
          name    = entry(key).name
          version = specs[name]&.version
          version ? "#{name} v#{version}" : name
        end
      end

      private

      # nil when the gem is loaded (now or already), else the LoadError.
      def load_error(key)
        return nil if loaded?(key)

        loader.call(entry(key).require_path)
        loaded?(key) ? nil : LoadError.new("it loaded but did not register itself with robot_lab")
      rescue LoadError => e
        e
      end

      def note_missing(key, line)
        return unless @noted.add?(key)

        notifier.call(line)
      end
    end

    reset!
  end
end
