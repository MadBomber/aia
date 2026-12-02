# frozen_string_literal: true

# lib/aia/skill_check.rb
#
# Finds skill folders that will not list or load cleanly. AIA loads any
# folder with a SKILL.md, but robot_lab's skill catalog silently skips a
# SKILL.md without a `name` or `description`, or with front matter it can't
# parse, so --list-skills reports those folders instead of hiding them.

require 'date'
require 'yaml'

module AIA
  module SkillCheck
    module_function

    SKILL_FILE = 'SKILL.md'

    # Stable problem codes (the --json contract) and their messages.
    # "%s" takes the detail, e.g. the YAML parser's error.
    MESSAGES = {
      'missing_skill_md'         => 'no SKILL.md; AIA cannot load this folder as a skill',
      'unreadable_skill_md'      => 'SKILL.md cannot be read: %s',
      'no_front_matter'          => 'SKILL.md has no front matter, so no name or description',
      'invalid_front_matter'     => 'front matter is not valid YAML: %s',
      'front_matter_not_mapping' => 'front matter is not a set of key: value pairs',
      'missing_name'             => 'front matter has no name',
      'name_not_string'          => 'front matter name is not a string',
      'missing_description'      => 'front matter has no description'
    }.freeze

    # Problems in every skill folder directly under +dir+, in folder order.
    # Hidden folders and plain files are not skill folders and are ignored.
    #
    # @param dir [String, nil] the skills directory
    # @return [Array<Hash>] { skill:, path:, problem:, message: } per problem
    def problems(dir)
      return [] unless dir && Dir.exist?(dir)

      Dir.children(dir).sort.flat_map do |entry|
        folder = File.join(dir, entry)
        next [] if entry.start_with?('.') || !File.directory?(folder)

        folder_problems(folder)
      end
    end

    # Problems in one skill folder.
    def folder_problems(folder)
      skill_md = File.join(folder, SKILL_FILE)
      return [problem(folder, folder, 'missing_skill_md')] unless File.file?(skill_md)

      content_problems(read(skill_md)).map { |code, detail| problem(folder, skill_md, code, detail) }
    end

    # [code, detail] pairs for SKILL.md content, or for the Exception
    # raised while reading it.
    def content_problems(content)
      return [['unreadable_skill_md', content.message]] if content.is_a?(Exception)

      text = SkillUtils.front_matter_text(content)
      return [['no_front_matter']] unless text

      front_matter = YAML.safe_load(text, permitted_classes: [Date, Time]) || {}
      return [['front_matter_not_mapping']] unless front_matter.is_a?(Hash)

      field_problems(front_matter)
    rescue Psych::Exception => e
      [['invalid_front_matter', e.message]]
    end

    # [code] pairs for the required front matter fields.
    def field_problems(front_matter)
      name = front_matter['name']
      found = []
      found << ['missing_name'] if blank?(name)
      found << ['name_not_string'] unless blank?(name) || name.is_a?(String)
      found << ['missing_description'] if blank?(front_matter['description'])
      found
    end

    def blank?(value) = value.to_s.strip.empty?

    # The file's text, or the SystemCallError that stopped the read.
    def read(path)
      File.read(path)
    rescue SystemCallError => e
      e
    end

    def problem(folder, path, code, detail = nil)
      message = MESSAGES.fetch(code)
      message = format(message, detail) if detail
      { skill: File.basename(folder), path: path, problem: code, message: message }
    end
  end
end
