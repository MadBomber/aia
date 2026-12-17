# lib/aia/skill_utils.rb

require 'date'
require 'yaml'
require_relative 'errors'
require_relative 'skill_check'

module AIA
  module SkillUtils
    extend self

    def path_based_id?(id)
      id.to_s.start_with?('/', './', '../', '~/')
    end

    # Parse a comma-separated skills string into a list of plain skill ids.
    # "security, ruby-style" => ["security", "ruby-style"]. Skill ids named by
    # a tool must be plain ids looked up within the skills directory, so any id
    # that reads as a filesystem path is refused with an AIA::CrewError.
    def split_skills(skills)
      ids = skills.to_s.split(',').map(&:strip).reject(&:empty?)
      paths = ids.select { |id| path_based_id?(id) }
      return ids if paths.empty?

      raise AIA::CrewError, "skills must be names within the skills directory, not file paths: #{paths.join(', ')}"
    end

    # The file a prompt ID names. A path-based ID ("./x", "~/p/x.md") is
    # expanded, gaining +extname+ when it has none; any other ID is
    # relative to +dir+.
    def prompt_file_path(prompt_id, dir:, extname:)
      id = prompt_id.to_s
      return File.join(dir, "#{id}#{extname}") unless path_based_id?(id)

      expanded = File.expand_path(id)
      File.extname(expanded).empty? ? "#{expanded}#{extname}" : expanded
    end

    # The YAML between a leading "---" line and the next "---", or nil when
    # +content+ has no front matter block.
    def front_matter_text(content)
      return unless content.start_with?('---')

      end_marker = content.index("\n---", 3)
      content[3...end_marker] if end_marker
    end

    def parse_front_matter(path)
      return {} unless File.exist?(path)
      yaml_text = front_matter_text(File.read(path))
      return {} unless yaml_text
      front_matter = YAML.safe_load(yaml_text, permitted_classes: [Date, Time])
      front_matter.is_a?(Hash) ? front_matter : {}
    rescue StandardError
      {}
    end

    # File extensions a skill given as a file path may have.
    SKILL_EXTENSIONS = %w[.md .markdown].freeze

    # Whether +path+ names a file that can't be a skill (not markdown).
    def non_markdown_skill_file?(path)
      File.file?(path) && !SKILL_EXTENSIONS.include?(File.extname(path).downcase)
    end

    # The warning for a skill path that names a non-markdown file.
    def non_markdown_skill_message(skill_id)
      "Skill '#{skill_id}' is not a markdown file (#{SKILL_EXTENSIONS.join(' or ')})"
    end

    # A skill directory or markdown file. Path IDs may name either; a file
    # must be markdown. Named skills are looked up in +base_dir+ only.
    def find_skill_dir(skill_name, base_dir)
      if path_based_id?(skill_name)
        expanded = File.expand_path(skill_name)
        return expanded if Dir.exist?(expanded)
        return expanded if File.file?(expanded) && !non_markdown_skill_file?(expanded)
        return nil
      end

      exact = File.join(base_dir, skill_name)
      return safe_skill_path(exact, base_dir) if Dir.exist?(exact)

      Dir.children(base_dir).sort.each do |entry|
        next unless entry.start_with?(skill_name)
        candidate = File.join(base_dir, entry)
        return safe_skill_path(candidate, base_dir) if Dir.exist?(candidate)
      end

      nil
    rescue Errno::ENOENT
      nil
    end

    def skill_body(content)
      return content unless content.start_with?('---')
      end_marker = content.index("\n---", 3)
      return content unless end_marker
      content[(end_marker + 4)..].lstrip
    end

    # Resolve the effective skills base directory from config.
    # Skills live in config.skills.dir (set via --skills-dir, the -c config file,
    # or the ~/.prompts/skills default). This is the single resolver used by both
    # skill loading and `--list-skills`, so what is listed is always loadable.
    #
    # @param config [AIA::Config] the AIA configuration
    # @return [String, nil] resolved base directory, or nil if not configured
    def skills_base_dir(config)
      config.skills&.dir
    end

    # Render the available skills as a markdown report — the body of --list-skills.
    # Resolves the directory via skills_base_dir (same as loading) and respects a
    # -c config file because it runs after config is built.
    #
    # @param config [AIA::Config]
    # @return [String] markdown listing, or a "no skills" message
    def list_skills_markdown(config)
      skills_markdown(skill_catalog(skills_base_dir(config)))
    end

    # The data behind --list-skills (both the markdown and the --json
    # output): every skill folder with a SKILL.md, plus the problems
    # AIA::SkillCheck finds in the directory.
    #
    # @param dir [String, nil] the skills directory
    # @return [Hash] { dir:, dir_exists:, skills: [...], problems: [...] }
    def skill_catalog(dir)
      exists = !dir.nil? && Dir.exist?(dir)
      ids = exists ? Dir.glob("*/SKILL.md", base: dir).map { |f| File.dirname(f) }.sort : []
      { dir: dir, dir_exists: exists, skills: ids.map { skill_catalog_entry(dir, it) }, problems: SkillCheck.problems(dir) }
    end

    # One skill: its folder name, path, and SKILL.md front matter.
    def skill_catalog_entry(dir, skill_id)
      path = File.join(dir, skill_id)
      front_matter = parse_front_matter(File.join(path, 'SKILL.md'))
      { id: skill_id, name: front_matter['name'], description: front_matter['description'],
        path: path, front_matter: front_matter }
    end

    # Render a skill_catalog as the --list-skills markdown report. A
    # "Problems" section follows the listing only when there are problems,
    # so a clean directory lists exactly as it always has.
    def skills_markdown(catalog)
      listing = skills_listing_markdown(catalog)
      problems = catalog[:problems]
      return listing if problems.empty?

      "#{listing.chomp}\n\n#{skill_problems_markdown(problems)}"
    end

    def skills_listing_markdown(catalog)
      dir = catalog[:dir]
      unless catalog[:dir_exists]
        return "No skills directory found at #{dir}\n" \
               "Create this directory and add skill subdirectories to use skills."
      end

      skills = catalog[:skills]
      if skills.empty?
        return "No skills found in #{dir}\n" \
               "Create subdirectories with a SKILL.md file to define skills."
      end

      skills.flat_map { skill_markdown_entry(it) }.join("\n")
    end

    # The "Problems" section: one line per AIA::SkillCheck problem.
    def skill_problems_markdown(problems)
      lines = problems.map { |problem| "- #{problem[:skill]}: #{problem[:message]}" }
      "## Problems\n\n#{lines.join("\n")}\n"
    end

    # Markdown lines for a single skill entry (heading + front-matter table).
    # Escapes pipe characters so values can't break the table.
    #
    # @return [Array<String>]
    def skill_markdown_entry(entry)
      front_matter = entry[:front_matter]
      lines = ["## #{entry[:id]}", ""]

      if front_matter.empty?
        lines << "_No front matter found in SKILL.md_"
      else
        lines.push(*front_matter_table(front_matter))
      end

      lines << ""
      lines
    end

    # A markdown Key/Value table of front matter, one row per key. Pipe
    # characters are escaped so values can't break the table.
    #
    # @return [Array<String>]
    def front_matter_table(front_matter)
      rows = front_matter.map { |key, value| "| #{key} | #{value.to_s.gsub('|', '\\|')} |" }
      ['| Key | Value |', '|-----|-------|', *rows]
    end

    # Load and concatenate content from multiple skills.
    # Used by both pipeline mode (prompt text injection) and chat mode
    # (system prompt injection) to honour the --skill CLI option.
    #
    # @param skill_ids [Array<String>] skill names or path-based IDs
    # @param skills_base_dir [String] base directory for named skills
    # @return [String, nil] joined skill bodies, or nil if none loaded
    def load_skills_content(skill_ids, skills_base_dir)
      ids = Array(skill_ids).reject { |s| s.nil? || s.strip.empty? }
      return nil if ids.empty?

      contents = ids.filter_map { |id| load_single_skill_content(id, skills_base_dir) }
      contents.empty? ? nil : contents.join("\n\n")
    end

    # Load the body of a single skill (front matter stripped).
    # Handles both name-based (looks in skills_base_dir) and path-based IDs.
    #
    # @param skill_id [String] skill name or path
    # @param skills_base_dir [String] base directory for named skills
    # @return [String, nil] skill body text, or nil on error
    def load_single_skill_content(skill_id, skills_base_dir)
      problem = skill_load_problem(skill_id, skills_base_dir)
      return skill_warning(problem) if problem

      skill_dir = find_skill_dir(skill_id, skills_base_dir)
      return skill_warning("Skill '#{skill_id}' not found in #{skills_base_dir}") unless skill_dir

      raw = read_skill_source(skill_dir)
      raw && skill_body(raw)
    rescue StandardError => e
      skill_warning("Could not load skill '#{skill_id}': #{e.message}")
    end

    # Why +skill_id+ can't be loaded before looking for it, or nil.
    def skill_load_problem(skill_id, skills_base_dir)
      path_id = path_based_id?(skill_id)
      unless path_id || (skills_base_dir && Dir.exist?(skills_base_dir))
        return "Skill '#{skill_id}' not loaded: skills directory #{skills_base_dir.inspect} does not exist"
      end
      return "#{non_markdown_skill_message(skill_id)}; not loaded" if path_id && non_markdown_skill_file?(File.expand_path(skill_id))

      nil
    end

    # The raw text of a found skill: the file itself, or the folder's SKILL.md.
    def read_skill_source(skill_dir)
      skill_source_text(skill_dir) || skill_warning("SKILL.md not found in #{skill_dir}")
    end

    # The text of the skill at +skill_path+: the file itself, or a folder's
    # SKILL.md. nil when the folder has no SKILL.md.
    #
    # @param skill_path [String] a skill file or a skill folder
    # @return [String, nil]
    def skill_source_text(skill_path)
      return File.read(skill_path) if File.file?(skill_path)

      skill_file = File.join(skill_path, 'SKILL.md')
      File.read(skill_file) if File.exist?(skill_file)
    end

    # Print a skill warning; returns nil so callers can `return skill_warning(...)`.
    def skill_warning(message)
      $stderr.puts "Warning: #{message}"
      nil
    end

    def safe_skill_path(path, dir)
      resolved = File.realpath(path)
      root = File.realpath(dir)
      root_with_separator = File.join(root, '')

      resolved == root || resolved.start_with?(root_with_separator) ? resolved : nil
    rescue Errno::ENOENT
      nil
    end
  end
end
