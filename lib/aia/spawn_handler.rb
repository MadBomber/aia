# frozen_string_literal: true

# lib/aia/spawn_handler.rb
#
# Dynamically creates specialist robots using robot_lab's spawn().
# The primary robot determines what kind of specialist is needed,
# spawns it on the shared bus, and collects the response.
# Specialists are cached for reuse within the session.

module AIA
  class SpawnHandler
    include ContentExtractor
    include HandlerProtocol

    MAX_CACHE_SIZE = 5

    def initialize(robot:, ui_presenter:, tracker:)
      @robot        = robot
      @ui_presenter = ui_presenter
      @tracker      = tracker
      @spawned      = {}
      @taught       = {} # role => the learnings its specialist was given
    end

    attr_writer :robot

    # Release all cached specialist robots.
    def cleanup!
      @spawned.clear
      @taught.clear
    end

    # Spawn a specialist robot to handle a prompt.
    #
    # @param context [HandlerContext] — reads context.prompt, context.specialist_type,
    #   and context.spawn_spec (explicit {name:, model:, provider:, system_prompt:})
    # @return [String, nil] specialist's response
    def handle(context)
      prompt  = context.prompt
      primary = @robot.chief
      primary.with_bus unless primary.respond_to?(:bus) && primary.bus

      role, instruction, spawn_opts = resolve_specialist(context, primary, prompt)
      specialist = specialist_for(primary, role, instruction, spawn_opts)

      @ui_presenter.display_info("Specialist '#{role}' responding...")

      result  = specialist.run(prompt, mcp: :inherit, tools: :inherit)
      content = extract_content(result)

      # Track in TrakFlow if available
      if AIA.task_coordinator&.available?
        AIA.task_coordinator.create_task(
          "Specialist: #{prompt[0, 60]}",
          assignee: role,
          labels:   %w[specialist spawned],
          creator:  primary.name
        )
      end

      @tracker.record_turn(
        model: AIA.config.models.first.name,
        input: prompt,
        result: result
      )

      content
    end

    private

    # The cached specialist for +role+, or a new one when there is none or
    # the chief's learnings changed since it was spawned (/learn, /forget):
    # a specialist holds the learnings its chief held when it was made.
    def specialist_for(primary, role, instruction, spawn_opts)
      lessons = primary.is_a?(RobotLab::Robot) ? primary.learnings.dup : []
      @spawned.delete(role) unless @taught[role] == lessons
      @spawned[role] ||= spawn_specialist(primary, role, instruction, spawn_opts).tap do |specialist|
        LearningReplay.teach([specialist], lessons)
        @taught[role] = lessons
      end
    end

    # Spawn a specialist from the chief with the chief's tools, the tool
    # approval settings and the robot guards, evicting the oldest cached
    # specialist when the cache is full.
    def spawn_specialist(primary, role, instruction, spawn_opts)
      config = AIA.config
      evict_oldest! if @spawned.size >= MAX_CACHE_SIZE
      primary.spawn(
        name: role, system_prompt: instruction,
        **chief_tool_opts(primary),
        **ToolApprover.options(config),
        **RobotFactory.infra_options(config), **spawn_opts
      )
    end

    # Decide the specialist's role, system prompt, and any model/provider
    # override, from (in priority order): an explicit /spawn spec, an explicit
    # specialist type, or LLM auto-detection.
    #
    # @return [Array(String, String, Hash)] [role, instruction, spawn_opts]
    def resolve_specialist(context, primary, prompt)
      if (spec = context.spawn_spec)
        [spec[:name], Crew.compose_system_prompt(spec), Crew.model_opts(spec)]
      elsif (type = context.specialist_type)
        [type, "You are a #{type} specialist. Answer precisely within your domain of expertise.", {}]
      else
        role, instruction = detect_specialist(primary, prompt)
        [role, instruction, {}]
      end
    end

    # The chief's local tools and MCP servers, so a specialist can do the
    # same work. Empty sets are left out.
    #
    # @return [Hash]
    def chief_tool_opts(primary)
      tools = Crew.chief_local_tools(primary)
      opts  = tools.empty? ? {} : { local_tools: tools }
      opts.merge(Crew.chief_mcp(primary))
    end

    def evict_oldest!
      role = @spawned.keys.first
      @spawned.delete(role)
      @taught.delete(role)
    end

    def detect_specialist(primary, prompt)
      @ui_presenter.display_info("Determining specialist type...")

      question = <<~PROMPT
        What type of specialist would best answer this question?
        Reply with exactly two lines:
        Line 1: specialist role (e.g., security_expert, data_scientist)
        Line 2: one-sentence instruction for the specialist

        Question: #{prompt}
      PROMPT
      result = RunPurpose.during('probe') { primary.run(question, mcp: :none, tools: :none) }

      reply = extract_content(result)
      lines = reply.strip.split("\n", 2)
      role        = lines[0]&.strip&.downcase&.gsub(/\s+/, "_") || "specialist"
      instruction = lines[1]&.strip || "You are a #{role}."

      [role, instruction]
    end
  end
end
