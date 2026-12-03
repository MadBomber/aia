# frozen_string_literal: true

# test/aia/learning_scope_test.rb
#
# AIA::LearningScope: which learnings file a session uses.

require_relative '../test_helper'
require 'tmpdir'
require_relative '../../lib/aia/learning_scope'

class LearningScopeTest < Minitest::Test
  def setup
    @root = File.realpath(Dir.mktmpdir('learning_scope'))
  end

  def teardown
    FileUtils.rm_rf(@root)
  end

  def test_global
    resolved = AIA::LearningScope.resolve('global', cwd: @root)

    assert_equal 'global', resolved.key
    assert_equal 'global', resolved.label
    assert_nil resolved.note
  end

  def test_an_unknown_scope_is_global
    assert_equal AIA::LearningScope::GLOBAL, AIA::LearningScope.resolve(nil, cwd: @root)
  end

  def test_project_uses_the_git_top_level
    repo = File.join(@root, 'my app')
    deep = File.join(repo, 'lib', 'deep')
    FileUtils.mkdir_p(deep)
    FileUtils.mkdir_p(File.join(repo, '.git'))

    resolved = AIA::LearningScope.resolve(:project, cwd: deep)

    assert_match(/\Aproject-my_app-\h{8}\z/, resolved.key)
    assert_equal "project #{repo}", resolved.label
    assert_equal resolved, AIA::LearningScope.resolve('project', cwd: repo)
  end

  def test_a_git_file_marks_a_worktree_root
    FileUtils.mkdir_p(File.join(@root, 'wt', 'src'))
    File.write(File.join(@root, 'wt', '.git'), 'gitdir: elsewhere')

    assert_equal File.join(@root, 'wt'), AIA::LearningScope.project_root(File.join(@root, 'wt', 'src'))
  end

  def test_project_outside_a_repository_uses_the_current_directory
    plain = File.join(@root, 'plain')
    FileUtils.mkdir_p(plain)
    File.stubs(:exist?).returns(false)

    assert_equal plain, AIA::LearningScope.project_root(plain)
  end

  def test_projects_with_the_same_base_name_get_different_files
    one = AIA::LearningScope.project('/work/a/app')
    two = AIA::LearningScope.project('/work/b/app')

    refute_equal one.key, two.key
    assert one.key.start_with?('project-app-')
  end

  def test_role
    resolved = AIA::LearningScope.resolve('role', cwd: @root, role: 'coder')

    assert_equal 'role-coder', resolved.key
    assert_equal 'role coder', resolved.label
  end

  def test_a_role_with_unsafe_characters_gets_a_hash
    one = AIA::LearningScope.role('ruby/expert')
    two = AIA::LearningScope.role('ruby_expert')

    assert_match(/\Arole-ruby_expert-\h{8}\z/, one.key)
    assert_equal 'role-ruby_expert', two.key
  end

  def test_role_without_a_role_falls_back_to_global_with_a_note
    resolved = AIA::LearningScope.resolve('role', cwd: @root, role: '  ')

    assert_equal 'global', resolved.key
    assert_equal 'Note: learnings.scope is role but no role is set; using the global learnings.', resolved.note
  end

  def test_role_ids_differing_only_in_case_get_different_lowercase_files
    lower = AIA::LearningScope.role('coder')
    upper = AIA::LearningScope.role('Coder')

    assert_equal 'role-coder', lower.key
    assert_match(/\Arole-coder-\h{8}\z/, upper.key)
    refute_equal lower.key.downcase, upper.key.downcase
  end

  def test_long_names_are_cut_and_keep_a_hash
    role    = AIA::LearningScope.role('a' * 300)
    project = AIA::LearningScope.project("/work/#{'B' * 300}")

    assert_match(/\Arole-a{40}-\h{8}\z/, role.key)
    assert_match(/\Aproject-b{40}-\h{8}\z/, project.key)
  end

  def test_project_root_resolves_symlinks
    repo = File.join(@root, 'repo')
    FileUtils.mkdir_p(File.join(repo, '.git'))
    link = File.join(@root, 'link')
    File.symlink(repo, link)

    assert_equal repo, AIA::LearningScope.project_root(link)
    assert_equal AIA::LearningScope.resolve(:project, cwd: repo), AIA::LearningScope.resolve(:project, cwd: link)
  end

  def test_slug
    assert_equal 'my_app', AIA::LearningScope.slug('my app')
    assert_equal 'unnamed', AIA::LearningScope.slug('/')
    assert_equal 'v1.2-x', AIA::LearningScope.slug('.v1.2-X')
  end
end
