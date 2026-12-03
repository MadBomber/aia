# frozen_string_literal: true

# test/aia/private_file_test.rb

require_relative '../test_helper'

class PrivateFileTest < Minitest::Test
  P = AIA::PrivateFile

  def setup
    @root = Dir.mktmpdir('private_file')
  end

  def teardown
    FileUtils.chmod_R(0o700, @root)
    FileUtils.rm_rf(@root)
  end

  def mode_of(path) = File.stat(path).mode & 0o777

  def test_prepare_dir_creates_0700
    dir = File.join(@root, 'new')
    P.prepare_dir(dir)
    assert_equal 0o700, mode_of(dir)
  end

  def test_prepare_dir_takes_group_and_other_access_off_its_own_directory
    dir = File.join(@root, 'open')
    Dir.mkdir(dir)
    File.chmod(0o755, dir)
    P.prepare_dir(dir)
    assert_equal 0o700, mode_of(dir)
  end

  def test_prepare_dir_never_adds_access
    dir = File.join(@root, 'readonly')
    Dir.mkdir(dir)
    File.chmod(0o555, dir)
    P.prepare_dir(dir)
    assert_equal 0o500, mode_of(dir)
  end

  def test_prepare_dir_leaves_an_existing_user_directory_alone
    dir = File.join(@root, 'mine')
    Dir.mkdir(dir)
    File.chmod(0o755, dir)
    P.prepare_dir(dir, enforce: false)
    assert_equal 0o755, mode_of(dir)
  end

  def test_write_atomically_writes_0600_and_leaves_no_temp_file
    path = File.join(@root, 'a.json')
    P.write_atomically(path, 'hello')
    assert_equal 'hello', File.read(path)
    assert_equal 0o600, mode_of(path)
    assert_equal ['a.json'], Dir.children(@root)
  end

  def test_write_atomically_syncs_the_file_before_the_rename_and_the_directory_after
    path   = File.join(@root, 'a.json')
    events = []
    File.any_instance.stubs(:fsync).with { events << :fsync }
    File.stubs(:rename).with { |*| events << :rename }
    P.write_atomically(path, 'x')
    assert_equal %i[fsync rename fsync], events
  end

  def test_write_atomically_removes_the_temp_file_when_the_rename_fails
    path = File.join(@root, 'a.json')
    File.stubs(:rename).raises(Errno::EACCES)
    assert_raises(Errno::EACCES) { P.write_atomically(path, 'x') }
    assert_empty Dir.children(@root)
  end

  def test_sync_dir_tolerates_a_file_system_that_cannot
    File.stubs(:open).raises(Errno::EINVAL)
    assert_nil P.sync_dir(@root)
  end

  def test_locked_holds_an_exclusive_lock
    path = File.join(@root, 'a.json')
    inner = nil
    P.locked(path) do
      File.open("#{path}.lock", 'a') { inner = it.flock(File::LOCK_EX | File::LOCK_NB) }
    end
    assert_equal false, inner
  end
end
