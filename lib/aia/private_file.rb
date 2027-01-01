# frozen_string_literal: true

# lib/aia/private_file.rb
#
# The file-safety steps aia's own stores share (LearningStore, SessionStore):
#
#   * .prepare_dir creates a directory 0700. On an existing directory it only
#     takes group and other access away, never adds any (a read-only
#     directory stays read-only), and only when +enforce+ is true (aia's own
#     directory, not one the user named) and the user owns it.
#   * .locked holds an exclusive flock on PATH.lock while the block runs, so
#     two aia processes do not interleave a read-check-write of PATH.
#   * .write_atomically writes through a temp file (PATH.PID.tmp, mode 0600)
#     that is fsynced and renamed over PATH; the directory is fsynced after
#     the rename so the new name survives a crash.

require 'fileutils'

module AIA
  module PrivateFile
    DIR_MODE  = 0o700
    FILE_MODE = 0o600

    module_function

    # @param dir [String]
    # @param enforce [Boolean] take group/other access off an existing directory
    # :reek:BooleanParameter :reek:ControlParameter -- the store knows whether the directory is its own
    def prepare_dir(dir, enforce: true)
      existed = Dir.exist?(dir)
      FileUtils.mkdir_p(dir, mode: DIR_MODE)
      return unless (enforce || !existed) && File.owned?(dir)

      mode = File.stat(dir).mode & 0o777
      File.chmod(mode & ~0o077, dir) unless mode.nobits?(0o077)
    end

    # Run the block holding an exclusive lock on +path+.lock.
    #
    # @param path [String]
    # @return [Object] the block's value
    def locked(path)
      File.open("#{path}.lock", 'a', FILE_MODE) do |lock|
        lock.flock(File::LOCK_EX)
        yield
      end
    end

    # Replace +path+ with +content+ through a synced temp file.
    #
    # @param path [String]
    # @param content [String]
    def write_atomically(path, content)
      temp = "#{path}.#{Process.pid}.tmp"
      File.open(temp, 'w', FILE_MODE) do |file|
        file.write(content)
        file.fsync
      end
      File.rename(temp, path)
      sync_dir(File.dirname(path))
    ensure
      FileUtils.rm_f(temp) if temp && File.exist?(temp)
    end

    # Remove temp files left by writes of +path+ that never finished:
    # PATH.PID.tmp for a process that is gone, or this one (no write of ours
    # is running while the caller holds the lock).
    #
    # @param path [String]
    def remove_orphans(path)
      Dir.glob("#{path}.*.tmp").each do |temp|
        pid = temp.delete_prefix("#{path}.").delete_suffix('.tmp')
        FileUtils.rm_f(temp) if pid.match?(/\A\d+\z/) && gone?(pid.to_i)
      end
    rescue SystemCallError
      nil # best effort: a leftover temp file harms nothing
    end

    # True when no process +pid+ is running (or it is this one).
    def gone?(pid)
      return true if pid == Process.pid

      Process.kill(0, pid)
      false
    rescue Errno::ESRCH
      true
    rescue Errno::EPERM
      false
    end

    # fsync a directory so a rename in it is durable.
    def sync_dir(dir)
      File.open(dir, &:fsync)
    rescue SystemCallError
      nil # not every file system can fsync a directory; the rename itself is done
    end
  end
end
