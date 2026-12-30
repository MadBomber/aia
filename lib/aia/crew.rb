# frozen_string_literal: true

require_relative 'skill_utils'

module AIA
  # Runtime management of the chat session's crew — the Network behind
  # AIA.client. After RobotFactory wraps every session in a crew, members can be
  # added and removed mid-conversation. Both the user (via /add_recruit and
  # /drop_recruit) and a robot (via a tool) funnel through here.
  module Crew
    module_function

    # Recruit a new robot into the running crew. The newcomer is spawned from
    # the crew's chief (sharing its bus), optionally on an explicit
    # model/provider, then added to the crew so it shows in /robots and answers
    # to @name. With no model it inherits the chief's model and provider.
    #
    # @param spec [Hash] {name:, model:, provider:, system_prompt:, skills:} (e.g. from SpawnSpecParser)
    # @param crew [RobotLab::Network] the crew to join: AIA.client, or a
    #   rebuilt crew not yet in place (/forget)
    # @return [RobotLab::Robot] the recruited robot
    # @raise [AIA::CrewError]
    def recruit(spec, crew = require_crew)
      name = spec[:name].to_s
      validate_recruit_name!(name)
      raise CrewError, "A crewmate named '#{name}' already exists." if member?(crew, name)

      robot = build_recruit(crew.chief, spec.merge(name: name))
      crew.add_robot(robot)
      robot
    end

    # Replace a crewmate with a fresh conversation on the same model/provider
    # and the given skills/system prompt. Keep the original until its
    # replacement is ready. The chief cannot be reskilled.
    #
    # @param name [String]
    # @param skills [Array<String>, nil] skill ids to assign as the new role
    # @param system_prompt [String, nil] extra system prompt appended after skills
    # @return [RobotLab::Robot] the re-skilled robot
    # @raise [AIA::CrewError]
    def reskill(name, skills: nil, system_prompt: nil)
      crew = require_crew
      name = name.to_s
      old  = find_member(crew, name)
      raise CrewError, "No crewmate named '#{name}'." unless old

      old_name = old.name
      raise CrewError, "Cannot reskill the chief '#{old_name}'." if chief?(crew, old_name)

      ensure_recruit(crew, old)
      robots = crew.robots
      replacement = build_recruit(
        crew.chief, name: old_name, model: old.model, provider: old.provider,
        skills: skills, system_prompt: system_prompt
      )
      unless robots[old_name].equal?(old)
        raise CrewError, "The crewmate '#{old_name}' changed while its replacement was being built."
      end

      # Overwrite the existing registry entry without removing it first.
      robots[old_name] = replacement
    end

    def validate_recruit_name!(name)
      raise CrewError, "Robot names may contain letters, digits, '_' and '-' only." unless name.match?(
        /\A#{MentionRouter::MENTION_NAME}\z/
      )
      return unless name.casecmp?(MentionRouter::BROADCAST_TOKEN)

      raise CrewError, "'#{name}' is reserved (@crew broadcasts to every member)."
    end
    private_class_method :validate_recruit_name!

    def build_recruit(chief, spec)
      robot = chief.spawn(name: spec[:name], system_prompt: compose_system_prompt(spec), **recruit_options(chief, spec))
      Participants.attach(LearningReplay.load(robot))
      robot
    end
    private_class_method :build_recruit

    # Roster robots are registered by model ID instead of name, and the
    # pipeline would still run them after a removal.
    def ensure_recruit(crew, member)
      return if crew.robots[member.name].equal?(member)

      raise CrewError, "'#{member.name}' is part of the model roster; use /model to change the models."
    end
    private_class_method :ensure_recruit

    # Drop a crewmate by name. The chief (the session's lead robot) cannot be
    # dropped.
    #
    # @param name [String]
    # @return [RobotLab::Robot] the removed robot
    # @raise [AIA::CrewError]
    def drop(name)
      crew = require_crew
      name = name.to_s
      member = find_member(crew, name)
      raise CrewError, "No crewmate named '#{name}'." unless member

      member_name = member.name
      raise CrewError, "Cannot drop the chief '#{member_name}'." if chief?(crew, member_name)

      ensure_recruit(crew, member)
      crew.remove_robot(member_name)
    end

    # The crew (Network) backing the current session.
    #
    # @return [RobotLab::Network]
    # @raise [AIA::CrewError] when the session isn't a crew
    def require_crew
      crew = AIA.client
      raise CrewError, "The active session is not a crew; cannot manage members." unless crew.respond_to?(:add_robot)

      crew
    end

    # Crew names are matched without regard to case, as @mentions are.
    #
    # @return [Boolean]
    def member?(crew, name)
      !find_member(crew, name).nil?
    end

    # @return [RobotLab::Robot, nil]
    def find_member(crew, name)
      crew.crew.find { |robot| robot.name.to_s.casecmp?(name.to_s) }
    end

    # @return [Boolean]
    def chief?(crew, name)
      crew.chief&.name.to_s.casecmp?(name.to_s)
    end

    # Build the recruit's system prompt (its role) from any assigned skills
    # followed by an explicit system prompt. Falls back to a simple default when
    # neither is given.
    #
    # @return [String]
    def compose_system_prompt(spec)
      parts = [skills_prompt(spec[:skills]), spec[:system_prompt]].compact
      parts.empty? ? "You are #{spec[:name]}." : parts.join("\n\n")
    end

    # Load the bodies of the named skills, joined, to seed a recruit's role.
    # Raises so the caller (user or chief) hears about an unknown skill rather
    # than silently recruiting a robot without the role it was meant to have.
    #
    # @param skill_ids [Array<String>, nil]
    # @return [String, nil]
    # @raise [AIA::CrewError]
    def skills_prompt(skill_ids)
      ids = Array(skill_ids).map(&:to_s).reject(&:empty?)
      return nil if ids.empty?

      base = AIA::SkillUtils.skills_base_dir(AIA.config)
      raise CrewError, "No skills directory is configured." unless base

      missing = ids.reject { |id| AIA::SkillUtils.find_skill_dir(id, base) }
      raise CrewError, "Skill(s) not found: #{missing.join(', ')}." unless missing.empty?

      AIA::SkillUtils.load_skills_content(ids, base)
    end

    # Model/provider override for an explicit recruit or /spawn. When a model is
    # given the provider is passed too (even nil) so it overrides the inherited
    # chief provider; with no model, {} lets the spawn inherit chief model + provider.
    #
    # @return [Hash]
    def model_opts(spec)
      return {} unless spec[:model]

      { model: spec[:model], provider: spec[:provider] }
    end

    # The chief's local tool instances, shared with the recruit so it can do the
    # same work (file/shell/etc.). Tool instances are effectively stateless, so
    # sharing them across crew members is safe.
    #
    # @return [Array]
    # The spawn options for a recruit of +chief+ beyond its name and system
    # prompt: the chief's tools (with fresh durable-memory tools) and MCP
    # servers, auto skills less its own, approval, infrastructure and model.
    #
    # @param chief [RobotLab::Robot]
    # @param spec [Hash] the recruit spec
    # @return [Hash]
    def recruit_options(chief, spec)
      RobotFactory.spawn_options(
        chief,
        local_tools: DurableMemory.fresh(chief_local_tools(chief)),
        **SkillsAuto.build_options(spec[:skills]), **chief_mcp(chief), **model_opts(spec)
      )
    end

    def chief_local_tools(chief)
      chief.respond_to?(:local_tools) ? Array(chief.local_tools) : []
    end

    # Hand the recruit the chief's MCP servers. When they are the live
    # RubyLLM::MCP instances aia connected at startup, the recruit shares the
    # chief's connections rather than opening fresh ones.
    #
    # @return [Hash] {mcp: [...]} or {}
    def chief_mcp(chief)
      servers = chief.respond_to?(:mcp_config) ? chief.mcp_config : nil
      servers.is_a?(Array) && servers.any? ? { mcp: servers } : {}
    end
  end
end
