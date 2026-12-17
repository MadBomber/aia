# lib/aia/directives/configuration_directives.rb

module AIA
  # :reek:TooManyMethods -- each config directive (/config, /model, /temperature, ...) plus its small value-parsing helpers
  class ConfigurationDirectives < Directive
    state_setting! :model

    desc "View or set configuration values"
    def config(args = [], context_manager = nil)
      args = Array(args)
      cfg  = AIA.config

      if args.empty?
        ap cfg.to_h
      elsif args.length == 1
        config_item = args.first
        ap({ config_item => read_config_value(cfg, config_item) })
      else
        config_item = args.shift
        # Only the separator in "key = value" is dropped; '=' inside a value stays.
        set_config_value(config_item, args.join(' ').strip.sub(/\A=\s*/, ''))
      end
      ""
    end
    alias cfg config

    desc "View or change the AI model"
    def model(args, context_manager = nil)
      cfg = AIA.config

      args.empty? ? show_models(cfg.models) : switch_models(cfg, args)
      ''
    end

    desc "Set the temperature parameter for AI responses"
    def temperature(args, context_manager = nil)
      config(args.prepend('temperature'), context_manager)
    end
    alias temp temperature

    desc "Set the top_p parameter for AI responses"
    def top_p(args, context_manager = nil)
      config(args.prepend('top_p'), context_manager)
    end
    alias topp top_p

    desc "Dump session cost/token metrics as CSV"
    # :reek:TooManyStatements -- two guards, then build, print and optionally append the CSV
    def cost(args = [], context_manager = nil)
      tracker = AIA.session_tracker
      unless tracker
        puts "No session tracker available."
        return ''
      end

      turns = tracker.turns.reject { |t| t[:type] == :model_switch }
      if turns.empty?
        puts "No turns recorded yet."
        return ''
      end

      csv = cost_csv(turns)
      puts
      puts csv
      puts

      out_file = AIA.config.output&.file
      File.open(out_file, 'a') { |f| f.puts csv } if out_file

      ''
    end

    private

    # /config KEY VALUE: coerce +raw+ to the key's type, check it, store it.
    # :reek:TooManyStatements -- coerce, two validity checks, then write and report; one guarded step per line
    def set_config_value(config_item, raw)
      new_value = coerce_config_value(config_item, raw)

      if new_value.is_a?(String) && numeric_config_key?(config_item)
        $stderr.puts "Warning: '#{config_item}' needs a number, got '#{new_value}'"
        return
      end

      problem = setting_problem(config_item, new_value)
      return $stderr.puts("Warning: #{problem}") if problem

      if write_config_value(config_item, new_value)
        AIA::LoggerManager.reconfigure_levels!
        note = next_session_note(config_item)
        $stderr.puts(note) if note
      else
        $stderr.puts "Warning: Unknown config option '#{config_item}'"
        AIA::LoggerManager.aia_logger.warn("Unknown config option '#{config_item}'")
      end
    end

    # A boolean key takes yes/no words; any other key the type of its default.
    def coerce_config_value(config_item, raw)
      robot_key = setting_key(config_item, :robot)
      return robot_unset_value(robot_key) if robot_key && RobotSettings.unset_word?(raw)

      # Resolve the leaf key name regardless of dot-notation (flags.debug → debug)
      leaf_key = config_item.to_s.split('.').last
      return %w[true t yes y on 1 yea yeah yep yup].include?(raw.downcase) if AIA.respond_to?("#{leaf_key}?")

      typed_config_value(config_item, raw)
    end

    # The key of a /config key in the +section+ config section
    # (robot.token_budget -> :token_budget for :robot), else nil.
    def setting_key(config_item, section)
      path = config_key_path(config_item)
      path.last if path&.first == section && path.size == 2
    end

    # What is wrong with a value for a key that is checked, or nil.
    def setting_problem(config_item, value)
      robot_setting_problem(config_item, value) || learnings_setting_problem(config_item, value) ||
        ExtensionSettings.problem(dotted_key(config_item), value)
    end

    # The note for a key read only when aia starts, or nil.
    def next_session_note(config_item)
      return LearningSettings::NEXT_SESSION_NOTE if setting_key(config_item, :learnings)

      ExtensionSettings::NEXT_SESSION_NOTE if ExtensionSettings::STARTUP_KEYS.include?(dotted_key(config_item))
    end

    # "skills.mode" for skills.mode or its flat CLI key skills_mode.
    def dotted_key(config_item)
      config_key_path(config_item)&.join('.')
    end

    # What is wrong with a robot: value (RobotSettings.problem), or nil.
    def robot_setting_problem(config_item, value)
      key = setting_key(config_item, :robot)
      key && RobotSettings.problem(key, value)
    end

    # What is wrong with a learnings: value (LearningSettings.problems), or nil.
    def learnings_setting_problem(config_item, value)
      key = setting_key(config_item, :learnings)
      key && LearningSettings.problems(key => value).first
    end

    # The value that removes a robot: setting (/config robot.KEY none):
    # auto_compact goes back to none, any other key to unset.
    def robot_unset_value(key)
      key == :auto_compact ? 'none' : nil
    end

    # One CSV row for a single recorded turn.
    def cost_row(turn, has_similarity)
      input_t  = turn[:input_tokens] || 0
      output_t = turn[:output_tokens] || 0

      row = [
        turn[:model],
        input_t,
        output_t,
        input_t + output_t,
        "$#{'%.5f' % (turn[:cost] || 0.0)}",
        "%.1fs" % (turn[:elapsed] || 0)
      ]

      if has_similarity
        sim = turn[:similarity]
        row << (sim.nil? ? 'ref' : "%.1f%%" % (sim * 100))
      end
      row
    end

    # The /cost CSV: a header, a row per turn and the TOTAL row. A similarity
    # column is added when a multi-model turn scored its answers, and a last
    # purpose column when a row was not the conversation (see RunPurpose).
    def cost_csv(turns)
      similarity = turns.any? { |t| t.key?(:similarity) }
      purpose    = turns.any? { |t| t[:purpose] }
      rows   = [cost_header(similarity), *turns.map { cost_row(it, similarity) }, cost_totals_row(turns, similarity)]
      labels = ['purpose', *turns.map { it[:purpose] }, nil]
      rows.zip(labels).map { |row, label| with_purpose(row, label, purpose).join(',') }.join("\n")
    end

    def cost_header(similarity)
      header = %w[model input_tokens output_tokens total_tokens cost elapsed]
      similarity ? header << 'similarity' : header
    end

    # +row+ with a last purpose column when +shown+ (some row of /cost was
    # not the conversation: compaction, a special mode, a probe ...).
    def with_purpose(row, purpose, shown)
      shown ? row << purpose.to_s : row
    end

    # The TOTAL summary row across all turns.
    # :reek:DuplicateMethodCall -- each turns.sum aggregates a different field; there is no shared value to hoist
    def cost_totals_row(turns, has_similarity)
      total_input  = turns.sum { |t| t[:input_tokens] || 0 }
      total_output = turns.sum { |t| t[:output_tokens] || 0 }
      total_cost   = turns.sum { |t| t[:cost] || 0.0 }
      max_elapsed  = turns.map { |t| t[:elapsed] || 0 }.max

      totals = [
        'TOTAL',
        total_input,
        total_output,
        total_input + total_output,
        "$#{'%.5f' % total_cost}",
        "%.1fs" % max_elapsed
      ]
      totals << '' if has_similarity
      totals
    end

    # Format a model spec's display name whether it is a ModelSpec or a bare string.
    def model_display_name(spec)
      spec.respond_to?(:name) ? spec.name : spec.to_s
    end

    def show_single_model(models)
      puts "Current Model:"
      puts "=============="
      model_name = model_display_name(models.first)
      begin
        model_info = RubyLLM::Models.find(model_name)
        puts model_info.to_h.pretty_inspect if model_info
      rescue StandardError
        puts "  #{model_name}"
      end
    end

    # :reek:TooManyStatements -- sequential terminal report: summary lines then a details block per model
    def show_multi_model(models)
      puts "Multi-Model Configuration:"
      puts "=========================="
      puts "Model count: #{models.size}"
      puts "Primary model: #{model_display_name(models.first)} (used for consensus when --consensus flag is enabled)"
      consensus = AIA.config.flags.consensus
      puts "Consensus mode: #{consensus.nil? ? 'auto-detect (disabled by default)' : consensus}"
      puts
      puts "Model Details:"
      puts "-" * 50

      models.each_with_index do |model_spec, index|
        puts "#{index + 1}. #{model_display_name(model_spec)}#{' (primary)' if index.zero?}"
        show_model_details(model_display_name(model_spec))
        puts
      end
    end

    def show_model_details(model_name)
      model_info = RubyLLM::Models.find(model_name)
      if model_info
        puts "   Provider: #{model_info.provider || 'Unknown'}"
        puts "   Context window: #{model_info.context_window || 'Unknown'}"
        puts "   Input cost: #{price_label(model_info.price(:input))}"
        puts "   Output cost: #{price_label(model_info.price(:output))}"
        puts "   Mode: #{modalities_label(model_info.modalities)}"
        puts "   Capabilities: #{(model_info.capabilities || []).join(', ')}" if model_info.capabilities&.any?
      else
        puts "   Details: Model not found in registry"
      end
    rescue StandardError => e
      puts "   Details: Unable to fetch (#{e.class.name}: #{e.message})"
    end

    def price_label(per_million)
      per_million ? "$#{per_million} per 1M tokens" : 'Unknown'
    end

    def modalities_label(modalities)
      input  = Array(modalities&.input)
      output = Array(modalities&.output)
      return 'Unknown' if input.empty? && output.empty?

      "#{input.join(', ')} -> #{output.join(', ')}"
    end

    # Convert a typed /config value to the type of the key's default
    # (numbers, booleans, lists). Unknown keys keep the string.
    def typed_config_value(config_item, raw)
      path = config_key_path(config_item)
      return raw unless path

      schema_default = AIA::Config.schema.dig(*path)
      AIA::ValueCaster.cast(raw, AIA::ValueCaster.default_for(path.join('.'), schema_default))
    end

    # True when the key's default is a number, so a value that didn't cast
    # (still a String) must not be stored.
    def numeric_config_key?(config_item)
      path = config_key_path(config_item)
      return false unless path

      schema_default = AIA::Config.schema.dig(*path)
      AIA::ValueCaster.default_for(path.join('.'), schema_default).is_a?(Numeric)
    end

    # Current value for a /config key, resolving dot-notation and flat CLI
    # keys (e.g. "temperature" -> llm.temperature). nil when unknown.
    def read_config_value(cfg, config_item)
      path = config_key_path(config_item) || [config_item.to_s]
      path.reduce(cfg) do |obj, part|
        break nil unless obj.respond_to?(part)

        config_value_at(obj, part)
      end
    end

    # A section's own key wins over a same-named method: learnings.max is
    # the setting, not Enumerable#max.
    def config_value_at(obj, part)
      obj.is_a?(MywayConfig::ConfigSection) && obj.key?(part.to_sym) ? obj[part.to_sym] : obj.public_send(part)
    end

    # The defaults.yml path for a /config key: "llm.temperature", a flat CLI
    # key such as "temperature", or a top-level key. nil when unknown.
    def config_key_path(config_item)
      key = config_item.to_s
      return key.split('.').map(&:to_sym) if key.include?('.')

      sym = key.to_sym
      AIA::Config::CLI_TO_NESTED_MAP[sym] || (AIA::Config.schema.key?(sym) ? [sym] : nil)
    end

    # Print the current model, or every model of a multi-model session.
    def show_models(models)
      puts
      models.size == 1 ? show_single_model(models) : show_multi_model(models)
      puts
    end

    # Switch to the comma-separated models in +args+ (aliases allowed),
    # carrying the conversation over per model_switch_history.
    def switch_models(cfg, args)
      model_names = args.join(' ').split(',').map(&:strip).reject(&:empty?)
      model_names = resolve_model_aliases(model_names, cfg.model_aliases)
      cfg.models = AIA::Config::TO_MODEL_SPECS.call(model_names)
      mode = HistoryTransfer.mode_for(cfg)
      puts "Switching to #{model_names.join(', ')} (conversation: #{mode})..." unless mode == :clean
      AIA.client = RobotFactory.rebuild(cfg, history_mode: mode)
    end

    # Replace names that exactly match a model alias (built in, or from the
    # model_aliases config key), keeping any =ROLE suffix.
    def resolve_model_aliases(model_names, custom_aliases)
      registry = AIA::ModelAliasRegistry.new(custom_aliases || {})
      model_names.map do |spec|
        name, role = spec.split('=', 2)
        name = registry.resolve(name) if registry.known?(name)
        role ? "#{name}=#{role}" : name
      end
    end

    # Apply a config value by key, supporting three forms:
    #   flat CLI key  — "debug"        → CLI_TO_NESTED_MAP routing
    #   dot-notation  — "flags.debug"  → navigate section.subkey
    #   direct setter — "log_level_override" → AIA.config.<key>=
    #
    # Returns true if the value was set, false if the key was unknown.
    # :reek:TooManyStatements -- three key-addressing forms (dot-notation walk, CLI map, direct setter) tried in order
    def write_config_value(config_item, new_value) # rubocop:disable Naming/PredicateMethod
      key_str = config_item.to_s
      cfg     = AIA.config

      # Dot-notation: walk the config object by path segments
      if key_str.include?('.')
        parts   = key_str.split('.')
        obj     = cfg
        parents = parts[0..-2]
        leaf    = parts.last

        parents.each do |part|
          obj = obj.respond_to?(part) ? obj.send(part) : nil
          return false if obj.nil?
        end

        if obj.respond_to?("#{leaf}=")
          obj.send("#{leaf}=", new_value)
          maybe_clear_log_override(leaf, new_value)
          return true
        end
        return false
      end

      # Flat CLI key via CLI_TO_NESTED_MAP (e.g. "debug" → flags.debug)
      if AIA::Config::CLI_TO_NESTED_MAP.key?(key_str.to_sym) &&
         cfg.respond_to?(:apply_overrides)
        cfg.apply_overrides({ key_str.to_sym => new_value })
        maybe_clear_log_override(key_str, new_value)
        return true
      end

      # Direct setter on the config object (e.g. "log_level_override")
      if cfg.respond_to?("#{key_str}=")
        cfg.send("#{key_str}=", new_value)
        return true
      end

      false
    end

    # When debug is disabled, clear log_level_override so the logger
    # drops back to its configured level rather than staying at DEBUG.
    def maybe_clear_log_override(key, value)
      return unless key.to_s == 'debug' && value == false

      cfg = AIA.config
      return unless cfg.respond_to?(:log_level_override=)

      cfg.log_level_override = nil if cfg.log_level_override.to_s == 'debug'
    end
  end
end
