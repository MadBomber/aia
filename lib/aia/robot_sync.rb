# frozen_string_literal: true

# lib/aia/robot_sync.rb
#
# The robot (or crew) is built once from the configuration at startup, but a
# prompt's front matter (model:, temperature:, top_p:, config: llm: ...) and
# chat directives (/temperature, /top_p, /config llm.*) change the
# configuration later. RobotSync runs before each prompt and chat turn and
# brings the running client in line with the configuration:
#
#   * the model list changed  -> rebuild the client (as /model does), carrying
#                                the conversation over per model_switch_history
#   * only LLM settings changed -> retune every robot in place, keeping history
#   * robot: guards changed     -> robot_lab offers no public way to change
#                                  them on a running robot, so they reach the
#                                  robots built from now on. A client with no
#                                  conversation yet (and no recruits) is
#                                  rebuilt right away, since nothing is lost:
#                                  that is how a prompt's front matter, or a
#                                  /config before the first turn, reaches the
#                                  chief. Otherwise RobotSync says which keys
#                                  changed and that they apply to robots built
#                                  from now on. Either way the new values are
#                                  checked first (RobotSettings.validate!).
#
# A client replaced elsewhere (e.g. by /model) becomes the new baseline.

module AIA
  class RobotSync
    # @param config [AIA::Config] the live configuration
    # @param client [RobotLab::Robot, RobotLab::Network, nil] the client as built
    # @param factory [#rebuild, #llm_params] builds and parameterizes clients
    # @param notify [#call] shows a one-line note to the user; stderr by
    #   default, so it never lands in piped output
    def initialize(config, client, factory: RobotFactory, notify: ->(line) { NarrationOutput.note(line) })
      @config  = config
      @factory = factory
      @notify  = notify
      record(client)
    end

    # @param client [RobotLab::Robot, RobotLab::Network] the current client
    # @return [RobotLab::Robot, RobotLab::Network] the client to use from now on
    def call(client)
      return record(client) unless client.equal?(@client)
      return rebuild if model_signature != @models
      return apply_guards(client) if guards_changed?

      retune_if_changed(client)
    end

    # True when the robot: settings differ from those the client was built with.
    def guards_changed?
      RobotSettings.values(@config) != @guards
    end

    # The robot: keys whose value differs from the client's baseline.
    #
    # @return [Array<Symbol>]
    def changed_guard_keys
      current = RobotSettings.values(@config)
      (current.keys | @guards.keys).reject { current[it] == @guards[it] }
    end

    # True when rebuilding +client+ loses nothing: it has no conversation yet
    # and no robot was recruited since it was built.
    #
    # @param client [RobotLab::Robot, RobotLab::Network]
    def fresh?(client)
      HistoryTransfer.conversation(client).empty? && HistoryTransfer.recipients(client).size == @crew_size
    end

    # The models (name, role) the client should be running.
    def model_signature
      Array(@config.models).map { [it.name, it.role] }
    end

    # Robot#update keywords for +params+ (from RobotFactory.llm_params).
    # top_p and the penalties go to the provider as request options; they are
    # always sent (possibly empty) so a value that was cleared is dropped.
    def self.update_options(params)
      options = {}
      options[:temperature]       = params[:temperature] if params.key?(:temperature)
      options[:max_output_tokens] = params[:max_tokens]  if params.key?(:max_tokens)
      options[:provider_options]  = params.slice(:top_p, :frequency_penalty, :presence_penalty)
      options
    end

    private

    # Check the changed robot: settings, then rebuild a fresh client or say
    # that the change reaches robots built from now on.
    #
    # @raise [AIA::ConfigurationError] for an invalid value
    def apply_guards(client)
      RobotSettings.validate!(RobotSettings.values(@config))
      return rebuild(:clean) if fresh?(client)

      @notify.call(RobotSettings.rebuild_note(*changed_guard_keys))
      @guards = RobotSettings.values(@config)
      retune_if_changed(client)
    end

    def rebuild(history_mode = HistoryTransfer.mode_for(@config))
      client = @factory.rebuild(@config, history_mode: history_mode)
      AIA.client = client
      record(client)
    end

    def retune_if_changed(client)
      # A change filtered out by the first model can still apply to another robot.
      params = @factory.llm_params(@config, nil)
      return client if params == @params

      clear_temperature = @params.key?(:temperature) && !params.key?(:temperature)
      limit_changed = @params.key?(:max_tokens) && @params[:max_tokens] != params[:max_tokens]

      HistoryTransfer.recipients(client).each do |robot|
        next unless robot.respond_to?(:update)

        spec = ModelSpec.new(name: robot.model, provider: robot.provider)
        options = self.class.update_options(@factory.llm_params(@config, spec))
        robot.update(**options)
        # Robot#update ignores nil values. Local models also lose their limit
        # when max_tokens returns to the cloud default.
        robot.chat.with_temperature(nil) if clear_temperature
        robot.chat.with_max_output_tokens(nil) if limit_changed && !options.key?(:max_output_tokens)
      end
      record(client)
    end

    def record(client)
      @client = client
      @models = model_signature
      @params = @factory.llm_params(@config, nil)
      @guards = RobotSettings.values(@config)
      @crew_size = HistoryTransfer.recipients(client).size
      client
    end
  end
end
