# frozen_string_literal: true

# lib/aia/config/cli_parser.rb
#
# Parses command-line arguments and returns a hash of overrides
# for the Config class.

require 'optparse'
require 'yaml'
require_relative 'model_spec'
require_relative '../errors'
require_relative '../skill_utils'
require_relative '../modality_query'
require_relative '../learning_scope'
require_relative '../extension_settings'

module AIA
  # rubocop:disable Metrics/ModuleLength
  module CLIParser
    # Typed robot guard options: [flag, type, help, robot: key].
    ROBOT_GUARD_OPTIONS = [
      ['--max-tool-rounds N',    Integer, 'Stop a robot turn after N tool calls',        :max_tool_rounds],
      ['--token-budget N',       Integer, 'Tokens (input + output) each robot may use', :token_budget],
      ['--cost-budget DOLLARS',  Float,   'US dollars each robot may spend',             :cost_budget]
    ].freeze

    # Optional robot_lab extension gems: [flag, type (nil for a switch), help, options key].
    EXTENSION_OPTIONS = [
      ['--audit-db PATH', String, 'Record every robot run and tool call in PATH (audit.db; needs robot_lab-audit)', :audit_db],
      ['--[no-]durable-memory', nil, 'Long-term memory for the crew (memory.durable; needs robot_lab-durable)', :durable_memory],
      ['--[no-]sandbox', nil, 'Confine AgentSkill scripts (sandbox.enabled; needs robot_lab-sandbox)', :sandbox_enabled],
      ['--skills-mode MODE', AIA::ExtensionSettings::SKILL_MODES,
       "How skills reach the robot: #{AIA::ExtensionSettings::SKILL_MODES.join(', ')} (skills.mode)", :skills_mode]
    ].freeze

    # The option groups, in the order --help lists them.
    OPTION_GROUPS = %i[
      setup_mode_options setup_session_options setup_model_options setup_file_options
      setup_prompt_options setup_ai_parameters setup_robot_options setup_learning_options
      setup_extension_options setup_audio_image_options setup_tool_options setup_utility_options
    ].freeze

    # Saved chat sessions: [flag, help, options key]. Each flag stores the
    # value OptionParser yields (the NAME, or true for a switch).
    SESSION_FLAGS = [
      ['--session NAME', 'Save the chat as session NAME, continuing it if it exists (needs --chat)', :session_name],
      ['--resume', 'Continue the most recently saved chat session (needs --chat)', :resume_session],
      ['--list-sessions', 'List saved chat sessions and exit', :list_sessions]
    ].freeze
    # The listing options --json applies to.
    JSON_LISTINGS = %i[list_skills list_tools list_roles mcp_list].freeze

    # The listing options that have no --json form.
    NON_JSON_LISTINGS = { list_providers: '--list-providers', list_models: '--list-models' }.freeze

    class << self
      # Parse CLI arguments and return a hash of overrides
      #
      # @return [Hash] configuration overrides from CLI
      def parse
        options = {}

        begin
          parser = create_option_parser(options)
          parser.parse!
        rescue OptionParser::ParseError, AIA::ConfigurationError => e
          report_parse_error(e)
        end

        # Post-parse so these work regardless of flag order (and after any
        # --require libs have been noted).
        json_error = json_flag_error(options)
        report_parse_error(AIA::ConfigurationError.new(json_error)) if json_error
        handle_list_providers(options)
        handle_list_models(options)

        # Store remaining args for prompt_id and context files
        options[:remaining_args] = ARGV.dup

        options
      end

      private

      def create_option_parser(options)
        OptionParser.new do |opts|
          setup_banner(opts)
          OPTION_GROUPS.each { send(it, opts, options) }
        end
      end

      def setup_banner(opts)
        opts.banner = "Usage: aia [options] [PROMPT_ID] [CONTEXT_FILE]*\n       " \
                      "aia [options] --chat [PROMPT_ID] [CONTEXT_FILE]*"
      end

      # :reek:TooManyStatements -- one opts.on registration per CLI flag; splitting the group would scatter related flags
      def setup_mode_options(opts, options)
        opts.separator "\nMode Options:"

        opts.on("--chat", "Begin a chat session with the LLM after processing all prompts in the pipeline") do
          options[:chat] = true
        end

        opts.on("-f", "--fuzzy", "Use fuzzy matching for prompt search") do
          unless system("which fzf > /dev/null 2>&1")
            $stderr.puts "Error: 'fzf' is not installed. Please install 'fzf' to use the --fuzzy option."
            exit 1
          end
          options[:fuzzy] = true
        end

        opts.on("--track-pipeline", "Track pipeline execution in TrakFlow") do
          options[:track_pipeline] = true
        end

        opts.on("--concurrent-auto", "Automatically parallelize independent MCP servers") do
          options[:concurrent_auto] = true
        end

        opts.on("-A", "--[no-]auto-tool-filter", "Use TF-IDF similarity-based tool filtering (default: on)") do |v|
          options[:auto_tool_filter] = v
        end
      end

      def setup_session_options(opts, options)
        opts.separator "\nSession Options:"
        SESSION_FLAGS.each do |flag, help, key|
          opts.on(flag, help) { |value| options[key] = value }
        end
      end

      # :reek:TooManyStatements -- one opts.on registration per CLI flag; splitting the group would scatter related flags
      def setup_model_options(opts, options)
        opts.separator "\nModel Options:"

        opts.on('--available-models [QUERY]', 'List available models matching optional query and exit') do |query|
          list_available_models(query)
        end

        opts.on('--provider SLUG',
                'Provider for models given without a provider/ prefix; also re-points ' \
                'models from AIA_MODEL or the config file at it, keeping their names. ' \
                'Scopes --list-models (any RubyLLM-registered provider)') do |slug|
          options[:provider] = slug
        end

        opts.on('--list-models', 'List the live models served by the --provider and exit') do
          options[:list_models] = true
        end

        opts.on('--list-providers', 'List the registered RubyLLM providers and exit') do
          options[:list_providers] = true
        end

        opts.on("-m MODEL", "--model MODEL",
                "Set LLM model(s). Format: MODEL[=ROLE][,MODEL[=ROLE]]... " \
                "Multiple models run in parallel; use --consensus to synthesize results") do |model_string|
          options[:models] = (options[:models] || []) + parse_models_with_roles(model_string)
        end

        opts.on("--[no-]consensus", "Enable/disable consensus mode for multi-model responses") do |consensus|
          options[:consensus] = consensus
        end

        opts.on("--list-roles", "List available roles and exit") do
          options[:list_roles] = true
        end

        opts.on("--sm", "--speech-model MODEL", "Set speech model") do |model|
          options[:speech_model] = model
        end

        opts.on("--tm", "--transcription-model MODEL", "Set transcription model") do |model|
          options[:transcription_model] = model
        end
      end

      # :reek:TooManyStatements -- one opts.on registration per CLI flag; splitting the group would scatter related flags
      def setup_file_options(opts, options)
        opts.separator "\nFile & Output Options:"

        opts.on("-c", "--config-file FILE", "Load additional config file") do |file|
          options[:extra_config_file] = file
        end

        opts.on("-o", "--[no-]output [FILE]", "Write response to FILE (default: temp.md; --no-output to disable)") do |file|
          options[:output] = if file == false
                               nil
                             elsif file.nil?
                               'temp.md'
                             else
                               File.expand_path(file, Dir.pwd)
                             end
        end

        opts.on("-a", "--[no-]append", "Append to output file instead of overwriting") do |append|
          options[:append] = append
        end

        opts.on("--[no-]history-file [FILE]", "Set conversation history file path") do |file|
          options[:history_file] = file
        end
      end

      # :reek:TooManyStatements -- one opts.on registration per CLI flag; splitting the group would scatter related flags
      # :reek:DuplicateMethodCall -- options[:pipeline] is appended inside two separate OptionParser closures
      def setup_prompt_options(opts, options)
        opts.separator "\nPrompt Options:"

        opts.on("--prompts-dir DIR", "Set directory containing prompt files") do |dir|
          options[:prompts_dir] = dir
        end

        opts.on("--plugins-dir DIR", "Set directory containing AIA plugin files") do |dir|
          options[:plugins_dir] = dir
        end

        opts.on("--roles-prefix PREFIX", "Set subdirectory name for role files (default: roles)") do |prefix|
          options[:roles_prefix] = prefix
        end

        opts.on("-r", "--role ROLE_ID", "Prepend role to prompt") do |role|
          options[:role] = role
        end

        opts.on("--skills-dir DIR", "Set directory containing skill subdirectories") do |dir|
          options[:skills_dir] = dir
        end

        opts.on("-s", "--skill SKILL_IDS", "Append skill(s) to prompt; comma-separated IDs or paths") do |skill_ids|
          options[:skills] ||= []
          options[:skills] += skill_ids.split(',').map(&:strip).reject(&:empty?)
        end

        opts.on("--list-skills", "List available skills and exit") do
          options[:list_skills] = true
        end

        opts.on("-n", "--next PROMPT_ID", "Set next prompt to process") do |next_prompt|
          options[:pipeline] ||= []
          options[:pipeline] << next_prompt
        end

        opts.on("-p PROMPTS", "--pipeline PROMPTS", "Set pipeline of comma-separated prompt IDs") do |pipeline|
          options[:pipeline] ||= []
          options[:pipeline] += pipeline.split(',').map(&:strip)
        end

        opts.on("--system-prompt TEXT", "Set the system prompt (literal text)") do |text|
          options[:system_prompt] = text
        end
      end

      def setup_ai_parameters(opts, options)
        opts.separator "\nGeneration Parameters:"

        opts.on("-t", "--temperature TEMP", Float, "Set temperature for text generation (default: 0.7)") do |temp|
          options[:temperature] = temp
        end

        opts.on("--max-tokens TOKENS", Integer, "Set maximum tokens for text generation (default: 32767)") do |tokens|
          options[:max_tokens] = tokens
        end

        opts.on("--top-p VALUE", Float, "Set top-p sampling value") do |value|
          options[:top_p] = value
        end

        opts.on("--frequency-penalty VALUE", Float, "Set frequency penalty value") do |value|
          options[:frequency_penalty] = value
        end

        opts.on("--presence-penalty VALUE", Float, "Set presence penalty value") do |value|
          options[:presence_penalty] = value
        end
      end

      # Robot guards: the robot: config section (see RobotSettings).
      def setup_robot_options(opts, options)
        opts.separator "\nRobot Guards:"

        opts.on("--[no-]auto-compact", "Compress older turns as the context window fills (robot.auto_compact)") do |on|
          options[:auto_compact] = on ? 'context_window' : 'none'
        end

        ROBOT_GUARD_OPTIONS.each do |flag, type, help, key|
          opts.on(flag, type, help) { |value| options[key] = value }
        end
      end

      # Learnings: the learnings: config section (see LearningSettings).
      def setup_learning_options(opts, options)
        opts.separator "\nLearnings:"

        opts.on("--[no-]learnings", "Save /learn learnings and load them in later sessions (learnings.enabled)") do |on|
          options[:learnings_enabled] = on
        end

        opts.on("--learnings-scope SCOPE", AIA::LearningScope::SCOPES,
                "Which saved learnings to use: #{AIA::LearningScope::SCOPES.join(', ')} (learnings.scope)") do |scope|
          options[:learnings_scope] = scope
        end
      end

      # Optional robot_lab extension gems (see Extensions, ExtensionSettings).
      def setup_extension_options(opts, options)
        opts.separator "\nExtension Gems:"
        EXTENSION_OPTIONS.each do |flag, type, help, key|
          opts.on(flag, *[type].compact, help) { |value| options[key] = value }
        end
      end

      # :reek:TooManyStatements -- one opts.on registration per CLI flag; splitting the group would scatter related flags
      def setup_audio_image_options(opts, options)
        opts.separator "\nAudio & Image Options:"

        opts.on("--speak", "Convert response to audio and play it") do
          options[:speak] = true
        end

        opts.on("--voice VOICE", "Set voice for speech output") do |voice|
          options[:voice] = voice
        end

        opts.on("--speak-command CMD", "Command used for TTS (default: say)") do |cmd|
          options[:speak_command] = cmd
        end

        opts.on("--paint", "Generate an image from the prompt instead of a text response") do
          options[:paint] = true
        end

        opts.on("--im", "--image-model MODEL", "Set image model for generation (default: gpt-image-1)") do |model|
          options[:image_model] = model
        end

        opts.on("--is", "--image-size SIZE", "Set image size for generation (default: 1024x1024)") do |size|
          options[:image_size] = size
        end

        opts.on("--iq", "--image-quality QUALITY", "Set image quality for generation (default: standard)") do |quality|
          options[:image_quality] = quality
        end

        opts.on("--style", "--image-style STYLE", "Set style for image generation") do |style|
          options[:image_style] = style
        end
      end

      # :reek:TooManyStatements -- one opts.on registration per CLI flag; splitting the group would scatter related flags
      def setup_tool_options(opts, options)
        opts.separator "\nTool & Extension Options:"

        opts.on('--allow-ruby-eval', 'Enable /ruby directive (executes arbitrary Ruby code with full process privileges)') do
          options[:allow_ruby_eval] = true
        end

        opts.on("--rq LIBS", "--require LIBS", "Require Ruby libraries for Ruby directive") do |libs|
          append_names(options, :require_libs, libs)
        end

        opts.on("--hook CLASS", "Register a robot_lab hook handler class (repeatable or comma-separated)") do |names|
          append_names(options, :hooks, names)
        end

        opts.on("--tools PATH_LIST", "Load tool(s) from path") do |path_list|
          options[:tool_paths] ||= []
          options[:tool_paths] |= process_tools_paths(path_list)
        end

        opts.on("--at", "--allowed-tools TOOLS_LIST", "Allow only these tools") do |tools_list|
          options[:allowed_tools] ||= []
          options[:allowed_tools] += tools_list.split(',').map(&:strip)
        end

        opts.on("--rt", "--rejected-tools TOOLS_LIST", "Reject these tools from use") do |tools_list|
          options[:rejected_tools] ||= []
          options[:rejected_tools] += tools_list.split(',').map(&:strip)
        end

        opts.on("--tool-approval MODE", %w[ask approve deny],
                "Tool calls that require approval: ask (default), approve, or deny") do |mode|
          options[:tool_approval] = mode
        end

        opts.on("--list-tools", "List available tools and exit (combine with --mcp-list for MCP tools)") do
          options[:list_tools] = true
        end
      end

      # Add the comma-separated names in +list+ to options[+key+], blanks dropped.
      def append_names(options, key, list)
        (options[key] ||= []).concat(list.split(',').map(&:strip).reject(&:empty?))
      end

      def setup_utility_options(opts, options)
        opts.separator "\nUtility Options:"
        setup_logging_options(opts, options)
        setup_output_options(opts, options)
        setup_listing_options(opts, options)
        setup_mcp_options(opts, options)
        setup_meta_options(opts, options)
      end

      # :reek:TooManyStatements -- one opts.on registration per CLI flag; splitting the group would scatter related flags
      def setup_logging_options(opts, options)
        opts.on("--log-level LEVEL", "Set log level (debug|info|warn|error|fatal)") do |level|
          level = level.downcase
          unless %w[debug info warn error fatal].include?(level)
            $stderr.puts "ERROR: Invalid log level '#{level}'. Must be one of: debug, info, warn, error, fatal"
            exit 1
          end
          options[:log_level_override] = level
          if level == 'debug'
            options[:debug] = true
            $DEBUG_ME = true
          end
        end

        opts.on("-d", "--debug", "Enable debug output (shortcut for --log-level debug)") do
          options[:debug] = true
          options[:log_level_override] = 'debug'
          $DEBUG_ME = true
        end

        opts.on("--no-debug", "Disable debug output") do
          options[:debug] = false
          $DEBUG_ME = false
        end

        opts.on("--log-to FILE", "Direct all loggers to FILE") do |file|
          options[:log_file_override] = file
        end

        opts.on("-v", "--[no-]verbose", "Enable verbose output") do |value|
          options[:verbose] = value
        end
      end

      # :reek:TooManyStatements -- one opts.on registration per CLI flag; splitting the group would scatter related flags
      def setup_output_options(opts, options)
        opts.on("--[no-]thinking", "Show raw thinking/reasoning blocks in output (default: off)") do |v|
          options[:thinking] = v
        end

        opts.on("--tokens", "Display token usage and elapsed response time after each turn") do
          options[:tokens] = true
        end

        opts.on("--cost", "Display cost calculations and elapsed time (implies --tokens)") do
          options[:cost] = true
          options[:tokens] = true
        end

        opts.on("--refresh DAYS", Integer, "Set refresh interval (days) for cached models list (default: 7)") do |days|
          options[:refresh] = days || 0
        end

        opts.on("--dump FILE", "Export current configuration to FILE and exit") do |file|
          options[:dump_file] = file
        end

        opts.on("--completion SHELL", "Generate shell completion script (bash|zsh|fish) and exit") do |shell|
          options[:completion] = shell
        end
      end

      def setup_listing_options(opts, options)
        opts.on("--json", "Print --list-skills, --list-tools, --list-roles or --mcp-list output as JSON") do
          options[:json_output] = true
        end
      end

      # :reek:TooManyStatements -- one opts.on registration per CLI flag; splitting the group would scatter related flags
      def setup_mcp_options(opts, options)
        opts.on("--mcp FILE", "Load MCP server(s) from JSON file (repeatable)") do |file|
          options[:mcp_files] ||= []
          options[:mcp_files] << file
        end

        opts.on("--no-mcp", "Disable all MCP server processing") do
          options[:no_mcp] = true
        end

        opts.on("--mcp-list", "List configured MCP servers and exit") do
          options[:mcp_list] = true
        end

        opts.on("--mu", "--mcp-use NAMES", "Use only these MCP servers (comma-separated)") do |names|
          options[:mcp_use] ||= []
          options[:mcp_use] += names.split(',').map(&:strip)
        end

        opts.on("--ms", "--mcp-skip NAMES", "Skip these named MCP servers (comma-separated)") do |names|
          options[:mcp_skip] ||= []
          options[:mcp_skip] += names.split(',').map(&:strip)
        end
      end

      def setup_meta_options(opts, _options)
        opts.on("--version", "Show version and exit") do
          puts AIA::VERSION
          exit
        end

        opts.on("-h", "--help", "Show this help and exit") do
          print_help(opts)
          exit
        end
      end

      def print_help(opts)
        puts <<~HELP

          AIA - Your AI Assistant (v#{AIA::VERSION})
            - Manage AI prompts with embedded directives
            - Integrate with shell and Ruby (ERB) processing
            - Run batch processes and prompt pipelines
            - Engage in interactive chat sessions
            - Use custom tools and MCP servers
            - Compare the same prompt across multiple models (--model m1,m2,m3 [--consensus])
            - Measure response time and token usage with --tokens; add cost with --cost
            - Benchmark concurrent vs. serial performance (/decompose reports speedup metrics)

        HELP

        puts opts

        puts <<~EXTRA

          Explore Further:
          - AIA GitHub Repository: https://github.com/MadBomber/aia
          - AIA Documentation:     https://madbomber.github.io/aia
          - AIA Changelog:         https://github.com/MadBomber/aia/blob/main/CHANGELOG.md
          - AIA Examples:          https://github.com/MadBomber/aia/tree/main/examples
          - Report an Issue:       https://github.com/MadBomber/aia/issues
          - RubyLLM Documentation: https://rubyllm.com
          - RubyLLM Tool Docs:     https://rubyllm.com/guides/tools
          - PromptManager Docs:    https://madbomber.github.io/prompt_manager
          - ERB Documentation:     https://docs.ruby-lang.org/en/master/ERB.html
          - MCP Specification:     https://modelcontextprotocol.io
          - RobotLab Docs:         https://github.com/MadBomber/robot_lab

        EXTRA
      end

      # Parse model string into array of ModelSpec-compatible hashes
      #
      # @param model_string [String] comma-separated models with optional roles
      # @return [Array<Hash>] array of model specs
      # :reek:TooManyStatements -- one-pass parser over MODEL[=ROLE] specs sharing the instance counter
      def parse_models_with_roles(model_string)
        models = []
        model_counts = Hash.new(0)

        # rubocop:disable-next Metrics/BlockLength
        model_string.split(',').each do |spec|
          spec.strip!

          if spec =~ /^=|=$/
            raise AIA::ConfigurationError, "Invalid model syntax: '#{spec}'. Expected format: MODEL[=ROLE]"
          end

          if spec.include?('=')
            model_name, role_name = spec.split('=', 2)
            model_name.strip!
            role_name.strip!

            model_counts[model_name] += 1
            instance = model_counts[model_name]

            models << {
              name: model_name,
              role: role_name,
              instance: instance,
              internal_id: instance > 1 ? "#{model_name}##{instance}" : model_name
            }
          else
            model_counts[spec] += 1
            instance = model_counts[spec]

            models << {
              name: spec,
              role: nil,
              instance: instance,
              internal_id: instance > 1 ? "#{spec}##{instance}" : spec
            }
          end
        end

        models
      end

      # Print a command-line error without a backtrace and exit 1. Covers every
      # OptionParser failure (unknown option, missing or invalid argument) and
      # configuration errors raised while options are parsed (e.g. a missing role).
      def report_parse_error(error)
        $stderr.puts "ERROR: #{error.message}"
        $stderr.puts '       use --help for usage report' if error.is_a?(OptionParser::ParseError)
        exit 1
      end

      # Why --json can't be used with these options, or nil when it can
      # (or wasn't given): it needs one of JSON_LISTINGS and works with no
      # other listing.
      def json_flag_error(options)
        return unless options[:json_output]

        unsupported = NON_JSON_LISTINGS.filter_map { |key, flag| flag if options[key] }
        return "--json does not apply to #{unsupported.join(' or ')}" if unsupported.any?
        return if JSON_LISTINGS.any? { options[it] }

        '--json needs a listing option: --list-skills, --list-tools, --list-roles or --mcp-list'
      end

      # Post-parse handler for `--list-providers`. Lists every provider
      # registered with RubyLLM (built-ins plus any --require'd gems) and exits.
      def handle_list_providers(options)
        return unless options[:list_providers]

        require_listed_libs(options)
        list_available_providers
      end

      def list_available_providers
        AIA::ProviderRegistry.load_installed_gems

        entries = AIA::ProviderRegistry.providers.sort.map { |slug, klass| provider_entry(slug, klass) }

        puts <<~OUTPUT

          Registered RubyLLM providers:
          #{'-' * 60}
          #{entries.join("\n")}

          #{entries.size} provider(s) registered
        OUTPUT

        exit
      end

      # One listing line per provider, annotated with what the provider
      # declares about itself: " (local)" and/or " (has API key)".
      def provider_entry(slug, klass)
        entry = "- #{slug}"
        entry += ' (local)' if klass.respond_to?(:local?) && klass.local?
        entry += ' (has API key)' if provider_api_key?(slug)
        entry
      end

      # Generic API-key detection: RubyLLM.config's <slug>_api_key (set by
      # robot_lab or the user), or the conventional <SLUG>_API_KEY env var
      # that robot_lab maps into it at session start.
      def provider_api_key?(slug)
        key_attr = :"#{slug}_api_key"
        config = RubyLLM.config
        return true if config.respond_to?(key_attr) && !config.public_send(key_attr).to_s.empty?

        !ENV.fetch("#{slug.upcase}_API_KEY", '').empty?
      end

      # Post-parse handler for `--provider SLUG --list-models`. Lists the
      # provider's live models (via RubyLLM's Provider#list_models) and exits.
      def handle_list_models(options)
        return unless options[:list_models]

        slug = options[:provider]
        if slug
          require_listed_libs(options)
          AIA::ProviderRegistry.apply_env_endpoints
          list_provider_models(slug)
        else
          $stderr.puts "ERROR: --list-models requires --provider SLUG " \
                       "(use --available-models to search the full model registry)"
          exit 1
        end
      end

      # `--require` libs may register additional RubyLLM providers, so load
      # them before resolving the provider slug.
      def require_listed_libs(options)
        Array(options[:require_libs]).each do |lib|
          require lib
        rescue LoadError => e
          $stderr.puts "Warning: Failed to require '#{lib}': #{e.message}"
        end
      end

      # :reek:TooManyStatements -- sequential --list-models report: resolve provider, list, summary, exit
      def list_provider_models(slug)
        if AIA::ProviderRegistry.available?(slug)
          entries = AIA::ProviderRegistry.instantiate(slug).list_models.map { |model| "- #{slug}/#{model.id}" }

          puts <<~OUTPUT

            #{slug} models:
            #{'-' * 60}
            #{entries.join("\n")}

            #{entries.size} #{slug} model(s) available
          OUTPUT

          exit
        else
          $stderr.puts "ERROR: unknown provider '#{slug}'. Registered providers: " \
                       "#{AIA::ProviderRegistry.slugs.sort.join(', ')}"
          exit 1
        end
      rescue StandardError => e
        $stderr.puts "ERROR: cannot list models for provider '#{slug}': #{e.message}"
        exit 1
      end

      # :reek:TooManyStatements -- sequential --available-models report: parse query, print matches, summary, exit
      def list_available_models(query)
        require 'ruby_llm'

        query = query.nil? ? [] : query.split(',')
        modality_terms, substring_terms = parse_model_query(query)

        header = "\nAvailable LLMs"
        header += " for #{query.join(' and ')}" if query.any?
        puts header + ':'
        puts

        counter = print_matching_models(modality_terms, substring_terms)

        puts if counter.positive?
        puts "#{counter} LLMs matching your query"
        puts

        exit
      end

      # Print each matching model entry; returns the number printed.
      def print_matching_models(modality_terms, substring_terms)
        RubyLLM.models.all.count do |llm|
          entry = format_model_entry(llm)
          visible = model_entry_visible?(llm, entry, modality_terms, substring_terms)
          puts entry if visible
          visible
        end
      end

      # Split a query into modality terms (e.g. "text_to_text", leading ':'
      # stripped) and plain substring terms.
      def parse_model_query(query)
        modality, substrings = query.partition { |q| ModalityQuery.modality_term?(q) }
        [modality.map { |q| q.delete_prefix(':') }, substrings]
      end

      def format_model_entry(llm)
        modalities = llm.modalities
        "- #{llm.id} (#{llm.provider}) #{modalities.input.join(',')} to #{modalities.output.join(',')}"
      end

      def model_entry_visible?(llm, entry, modality_terms, substring_terms)
        modality_terms.all? { |q| ModalityQuery.matches?(llm.modalities, q) } &&
          substring_terms.all? { |q| entry.include?(q) }
      end
      # rubocop:enable Metrics/ModuleLength

      # :reek:DuplicateMethodCall -- each `exit 1` terminates a distinct validation failure; there is no value to hoist
      def process_tools_paths(path_list)
        paths = []

        if path_list.empty?
          $stderr.puts "No list of paths for --tools option"
          exit 1
        end

        path_list.split(',').map(&:strip).uniq.each do |a_path|
          if File.exist?(a_path)
            if File.file?(a_path)
              if File.extname(a_path) == '.rb'
                paths << a_path
              else
                $stderr.puts "file should have *.rb extension: #{a_path}"
                exit 1
              end
            elsif File.directory?(a_path)
              rb_files = Dir.glob(File.join(a_path, '*.rb'))
              paths += rb_files
            end
          else
            $stderr.puts "file/dir path is not valid: #{a_path}"
            exit 1
          end
        end

        paths.uniq
      end
    end
  end
end
