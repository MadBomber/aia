# frozen_string_literal: true

# lib/aia/learning_scope.rb
#
# Which learnings file a session uses (learnings.scope):
#
#   global  -> global.md, shared by every session
#   project -> one file per project: the nearest directory holding a .git
#              entry (so each git worktree and submodule is a project of its
#              own), else the current directory, with symlinks resolved. The
#              name is the directory's base name plus a short hash of its
#              full path (project-my_app-3f2a9c1d.md), readable and safe when
#              two projects share a base name.
#   role    -> one file per role (--role): role-coder.md. A role id that is
#              not already a short lowercase file name (uppercase, spaces,
#              slashes, very long) is cleaned up and gets a hash of the id:
#              role-my_role-1a2b3c4d.md. Without a role the session falls
#              back to the global file and says so.
#
# Names are lowercase, so the same scope finds the same file on a
# case-insensitive file system, and the readable part is cut to SLUG_MAX
# characters.

require 'digest'

module AIA
  module LearningScope
    SCOPES = %w[global project role].freeze

    # The longest readable part of a file name.
    SLUG_MAX = 40

    # key: the file's base name; label: how the scope is shown to the user;
    # note: a one-line notice (the role fallback), or nil.
    Resolved = Data.define(:key, :label, :note)

    GLOBAL = Resolved.new(key: 'global', label: 'global', note: nil)

    module_function

    # @param scope [String, Symbol] one of SCOPES
    # @param cwd [String] the current directory
    # @param role [String, nil] the active role id, without the roles prefix
    # @return [Resolved]
    def resolve(scope, cwd:, role: nil)
      case scope.to_s
      when 'project' then project(project_root(cwd))
      when 'role'    then role(role)
      else GLOBAL
      end
    end

    # @param root [String] the project directory
    # @return [Resolved]
    def project(root)
      name = slug(File.basename(root))
      Resolved.new(key: "project-#{name}-#{short_hash(root)}", label: "project #{root}", note: nil)
    end

    # @param role [String, nil]
    # @return [Resolved]
    def role(role)
      id = role.to_s.strip
      if id.empty?
        return Resolved.new(key: GLOBAL.key, label: GLOBAL.label,
                            note: 'Note: learnings.scope is role but no role is set; using the global learnings.')
      end

      name = slug(id)
      name = "#{name}-#{short_hash(id)}" unless name == id
      Resolved.new(key: "role-#{name}", label: "role #{id}", note: nil)
    end

    # The nearest directory at or above +dir+ holding a .git entry (a
    # directory, or a file in a worktree or submodule), else +dir+ itself;
    # symlinks resolved.
    #
    # @param dir [String]
    # @return [String]
    def project_root(dir)
      start = real(File.expand_path(dir))
      found = ascend(start).find { File.exist?(File.join(it, '.git')) }
      found || start
    end

    # +path+ with symlinks resolved, or as given when it cannot be.
    def real(path)
      File.realpath(path)
    rescue SystemCallError
      path
    end

    # +dir+ and each of its parents, nearest first.
    def ascend(dir)
      Pathname.new(dir).ascend.map(&:to_s)
    end

    # +text+ lowercased, reduced to letters, digits, dot, dash and
    # underscore, and cut to SLUG_MAX characters.
    def slug(text)
      cleaned = text.to_s.downcase.gsub(/[^a-z0-9._-]+/, '_').gsub(/\A[._]+|_+\z/, '')[0, SLUG_MAX]
      cleaned.empty? ? 'unnamed' : cleaned
    end

    def short_hash(text)
      Digest::SHA256.hexdigest(text.to_s)[0, 8]
    end
  end
end
