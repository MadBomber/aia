# frozen_string_literal: true

# lib/aia/skills_auto.rb
#
# skills.mode: auto (--skills-mode auto, AIA_SKILLS__MODE). aia still pastes
# the skills named with --skill (inline, the default and today's only
# mode); auto also hands every other skill in the skills directory to
# robot_lab (RobotLab.build(skills:)) for the robots that take part in the
# conversation. robot_lab then compares each message with each skill's
# description (robot_lab-document_store embeddings) and, for a skill that
# matches, puts its SKILL.md text in front of the system prompt and offers
# its scripts/ as tools for that message only.
#
# Limits of robot_lab 0.6.2:
#
#   * Its skill catalog (AgentSkillCatalog) reads ~/.prompts/skills only;
#     nothing public points it anywhere else. With skills.dir (--skills-dir)
#     set to another directory, auto is not used: aia says why in one line
#     and pastes skills inline as before.
#   * It needs robot_lab-document_store; without it, one line and inline.
#   * It offers all of a matched skill's scripts or none, so a skill with a
#     script --allowed-tools or --rejected-tools removes is not offered.
#
# Skill scripts run code. Each script tool is declared as needing approval,
# so tools.approval decides whether it runs (ask by default). robot_lab-
# sandbox (sandbox.enabled) confines them; without it they run unconfined.

require_relative 'extensions'
require_relative 'extension_settings'
require_relative 'narration'

module AIA
  module SkillsAuto
    INLINE = 'Using skills.mode inline.'
    NOTE   = ->(line) { NarrationOutput.note(line) }

    class << self
      # @return [#call] () -> the skill catalog (#all) robot_lab uses
      attr_accessor :catalog_reader

      # @return [#call] () -> the directory that catalog reads
      attr_accessor :root_reader

      # Inline mode, reading robot_lab's own catalog.
      def reset!
        @ids            = nil
        @catalog_reader = -> { RobotLab::AgentSkillCatalog.instance }
        @root_reader    = -> { RobotLab::AgentSkillCatalog::SKILLS_ROOT.to_s }
      end

      # Turn auto mode on when skills.mode is auto and it can work.
      #
      # @param config [AIA::Config]
      # @param notify [#call] shows a one-line note
      # @return [Array<String>] the skill names handed to robot_lab
      def start(config, notify: NOTE)
        return [] unless usable?(config, notify)

        @ids = offer(Array(config.prompts.skills), config, notify)
        Extensions.activate(:document_store)
        notify.call(started_line(@ids.size, config))
        @ids
      end

      # Whether auto mode is asked for and can work; when it is asked for
      # but cannot, one line says why.
      #
      # @param config [AIA::Config]
      # @param notify [#call]
      def usable?(config, notify)
        return false unless ExtensionSettings.skills_mode(config) == 'auto'
        return false unless Extensions.require!(:document_store, setting: 'skills.mode auto', outcome: INLINE)

        readable?(config.skills.dir.to_s, notify)
      end

      # Whether robot_lab's catalog reads +dir+; one line when it does not.
      #
      # @param dir [String] skills.dir
      # @param notify [#call]
      def readable?(dir, notify)
        problem = root_problem(dir, root_reader.call)
        notify.call("#{problem} #{INLINE}") if problem
        problem.nil?
      end

      # Hand the catalog's skills, less the +inline+ ones and those whose
      # scripts the tool filters remove, to robot_lab, each script needing
      # approval; their names.
      #
      # @param inline [Array<String>] --skill ids
      # @param config [AIA::Config]
      # @param notify [#call]
      # @return [Array<String>]
      def offer(inline, config, notify)
        skills = unfiltered(offered(catalog_reader.call.all, inline), config, notify)
        skills.each { require_approval(it) }
        skills.map(&:name)
      end

      # +skills+ less those with a script --allowed-tools or --rejected-tools
      # removes. robot_lab offers all of a matched skill's scripts or none, so
      # such a skill is withheld whole, and one line names it.
      #
      # @param skills [Array<RobotLab::AgentSkill>]
      # @param config [AIA::Config]
      # @param notify [#call]
      # @return [Array<RobotLab::AgentSkill>]
      def unfiltered(skills, config, notify)
        held = skills.reject { |skill| skill.script_tools.all? { ToolLoader.name_passes?(it.name, config) } }
        notify.call(withheld_line(held)) unless held.empty?
        skills - held
      end

      # The line naming the skills withheld for their scripts' names.
      #
      # @param held [Array<RobotLab::AgentSkill>]
      # @return [String]
      def withheld_line(held)
        names = held.map(&:name).join(', ')
        "skills.mode auto: not offering #{names}, whose scripts --allowed-tools or --rejected-tools filter out."
      end

      # @return [Array<String>] the skill names handed to robot_lab ([] inline)
      def ids
        Array(@ids)
      end

      # The RobotLab.build options for a robot that takes part in the
      # conversation: skills: in auto mode, none otherwise. +inline+ names
      # skills that robot has pasted into its system prompt already (a
      # recruit's own skills), which are left out.
      #
      # @param inline [Array<String>] skill ids
      # @return [Hash]
      def build_options(inline = [])
        pasted = Array(inline).map { File.basename(it.to_s) }
        offered = ids - pasted
        offered.empty? ? {} : { skills: offered }
      end

      # Why robot_lab's catalog cannot read +dir+, or nil when it is the
      # directory the catalog reads.
      #
      # @param dir [String] skills.dir
      # @param root [String] the catalog's directory
      # @return [String, nil]
      def root_problem(dir, root)
        return nil if same_dir?(dir, root)

        "skills.mode auto works only with skills in #{root} (robot_lab reads AgentSkills from there alone), " \
          "and skills.dir is #{dir}."
      end

      # The catalog's skills, less those pasted inline (named by --skill
      # with their name, folder name or path).
      #
      # @param skills [Array<RobotLab::AgentSkill>]
      # @param inline [Array<String>] --skill ids
      # @return [Array<RobotLab::AgentSkill>]
      def offered(skills, inline)
        skills.reject do |skill|
          folder = skill.path.to_s
          inline.any? { |id| [skill.name, File.basename(folder)].include?(id) || File.expand_path(id) == folder }
        end
      end

      # Have tools.approval decide whether each of +skill+'s scripts runs.
      #
      # @param skill [RobotLab::AgentSkill]
      def require_approval(skill)
        skill.script_tools.each { it.class.requires_approval }
      end

      private

      def same_dir?(one, other)
        File.expand_path(one) == File.expand_path(other) || real(one) == real(other)
      end

      def real(dir)
        File.realpath(dir)
      rescue SystemCallError
        dir
      end

      def started_line(count, config)
        confinement = Extensions.active?(:sandbox) ? 'confined by robot_lab-sandbox' : 'unconfined (see sandbox.enabled)'
        "skills.mode auto: robot_lab matches #{count} #{count == 1 ? 'skill' : 'skills'} in #{config.skills.dir} to each message; " \
          "their scripts run after tools.approval (#{ToolApprover.mode_for(config)}), #{confinement}."
      end
    end

    reset!
  end
end
