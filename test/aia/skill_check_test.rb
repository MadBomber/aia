# frozen_string_literal: true

require_relative '../test_helper'
require 'tmpdir'
require 'fileutils'

class SkillCheckTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir('aia_skill_check')
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def skill(name, content)
    FileUtils.mkdir_p(File.join(@dir, name))
    File.write(File.join(@dir, name, 'SKILL.md'), content) if content
  end

  def codes_for(name)
    AIA::SkillCheck.problems(@dir).select { it[:skill] == name }.map { it[:problem] }
  end

  def test_clean_skill_has_no_problems
    skill('good', "---\nname: good\ndescription: Works.\n---\nBody\n")
    assert_empty AIA::SkillCheck.problems(@dir)
  end

  def test_folder_without_skill_md
    skill('empty', nil)
    problem = AIA::SkillCheck.problems(@dir).first

    assert_equal 'empty', problem[:skill]
    assert_equal File.join(@dir, 'empty'), problem[:path]
    assert_equal 'missing_skill_md', problem[:problem]
    assert_match(/no SKILL\.md/, problem[:message])
  end

  def test_skill_md_without_front_matter
    skill('bare', "# Just text\n")
    assert_equal ['no_front_matter'], codes_for('bare')
  end

  def test_unterminated_front_matter_counts_as_none
    skill('open', "---\nname: open\n")
    assert_equal ['no_front_matter'], codes_for('open')
  end

  def test_unparseable_front_matter
    skill('broken', "---\nname: [unclosed\n---\n")
    problem = AIA::SkillCheck.problems(@dir).first

    assert_equal 'invalid_front_matter', problem[:problem]
    assert_equal File.join(@dir, 'broken', 'SKILL.md'), problem[:path]
    assert_match(/not valid YAML: /, problem[:message])
  end

  def test_front_matter_that_is_not_a_mapping
    skill('listy', "---\n- one\n- two\n---\n")
    assert_equal ['front_matter_not_mapping'], codes_for('listy')
  end

  def test_empty_front_matter_is_missing_both_fields
    skill('blank', "---\n---\nBody\n")
    assert_equal %w[missing_name missing_description], codes_for('blank')
  end

  def test_missing_name
    skill('anon', "---\ndescription: Something.\n---\n")
    assert_equal ['missing_name'], codes_for('anon')
  end

  def test_missing_description
    skill('terse', "---\nname: terse\ndescription: '  '\n---\n")
    assert_equal ['missing_description'], codes_for('terse')
  end

  def test_name_that_is_not_a_string
    skill('numbered', "---\nname: 42\ndescription: A number.\n---\n")
    assert_equal ['name_not_string'], codes_for('numbered')
  end

  def test_dates_in_front_matter_parse
    skill('dated', "---\nname: dated\ndescription: Has a date.\ncreated: 2026-01-02\n---\n")
    assert_empty AIA::SkillCheck.problems(@dir)
  end

  def test_ignores_hidden_folders_and_plain_files
    FileUtils.mkdir_p(File.join(@dir, '.git'))
    File.write(File.join(@dir, 'notes.md'), 'notes')
    assert_empty AIA::SkillCheck.problems(@dir)
  end

  def test_problems_are_in_folder_order
    skill('zeta', nil)
    skill('alpha', nil)
    assert_equal(%w[alpha zeta], AIA::SkillCheck.problems(@dir).map { it[:skill] })
  end

  def test_missing_or_nil_dir_has_no_problems
    assert_empty AIA::SkillCheck.problems(nil)
    assert_empty AIA::SkillCheck.problems(File.join(@dir, 'nope'))
  end

  def test_unreadable_skill_md
    error = Errno::EACCES.new('SKILL.md')
    assert_equal [['unreadable_skill_md', error.message]], AIA::SkillCheck.content_problems(error)
  end

  def test_read_returns_the_error_for_an_unreadable_file
    assert_kind_of Errno::ENOENT, AIA::SkillCheck.read(File.join(@dir, 'missing.md'))
  end

  def test_unreadable_message_carries_the_detail
    problem = AIA::SkillCheck.problem('/x/skill', '/x/skill/SKILL.md', 'unreadable_skill_md', 'Permission denied')
    assert_equal 'SKILL.md cannot be read: Permission denied', problem[:message]
  end

  def test_every_code_has_a_message
    codes = %w[missing_skill_md unreadable_skill_md no_front_matter invalid_front_matter
               front_matter_not_mapping missing_name name_not_string missing_description]
    assert_equal codes.sort, AIA::SkillCheck::MESSAGES.keys.sort
  end
end

class SkillCatalogTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir('aia_skill_catalog')
  end

  def teardown
    FileUtils.remove_entry(@dir)
  end

  def test_catalog_entries_carry_front_matter_and_path
    FileUtils.mkdir_p(File.join(@dir, 'alpha'))
    File.write(File.join(@dir, 'alpha', 'SKILL.md'), "---\nname: Alpha\ndescription: First.\ntags: [a]\n---\n")

    catalog = AIA::SkillUtils.skill_catalog(@dir)

    assert_equal @dir, catalog[:dir]
    assert catalog[:dir_exists]
    assert_equal [{ id: 'alpha', name: 'Alpha', description: 'First.', path: File.join(@dir, 'alpha'),
                    front_matter: { 'name' => 'Alpha', 'description' => 'First.', 'tags' => ['a'] } }],
                 catalog[:skills]
    assert_empty catalog[:problems]
  end

  def test_catalog_includes_problems
    FileUtils.mkdir_p(File.join(@dir, 'hollow'))
    assert_equal(['missing_skill_md'], AIA::SkillUtils.skill_catalog(@dir)[:problems].map { it[:problem] })
  end

  def test_catalog_for_missing_dir
    missing = File.join(@dir, 'nope')
    assert_equal({ dir: missing, dir_exists: false, skills: [], problems: [] }, AIA::SkillUtils.skill_catalog(missing))
    assert_equal({ dir: nil, dir_exists: false, skills: [], problems: [] }, AIA::SkillUtils.skill_catalog(nil))
  end

  def test_front_matter_text
    assert_equal "\nname: x", AIA::SkillUtils.front_matter_text("---\nname: x\n---\nbody")
    assert_nil AIA::SkillUtils.front_matter_text("no front matter")
    assert_nil AIA::SkillUtils.front_matter_text("---\nunterminated")
  end

  def test_skill_problems_markdown
    problems = [{ skill: 'a', message: 'front matter has no name' }, { skill: 'b', message: 'no SKILL.md' }]
    assert_equal "## Problems\n\n- a: front matter has no name\n- b: no SKILL.md\n",
                 AIA::SkillUtils.skill_problems_markdown(problems)
  end
end
