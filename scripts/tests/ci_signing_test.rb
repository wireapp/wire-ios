# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../ci_signing'

class CISigningTest < Minitest::Test
  def setup
    @root = File.realpath(Dir.mktmpdir('signing-test-'))
    @keychains = ['/Users/ci/Library/Keychains/login.keychain-db']
    @commands = []
    @security = lambda do |*args|
      @commands << args
      case args.first
      when 'create-keychain'
        File.write(args.last, 'test keychain')
        @keychains << args.last
        raise 'simulated partial creation failure' if @fail_create
      when 'list-keychains'
        if args[3] == '-s'
          @keychains = args.drop(4)
        else
          @keychains.map { |path| path.dump }.join("\n")
        end
      when 'delete-keychain'
        File.delete(args.last)
      when 'default-keychain'
        'login.keychain-db'
      when 'find-identity'
        "1) #{'A' * 40} Apple Distribution"
      end.to_s
    end
  end

  def teardown
    FileUtils.remove_entry(@root)
  end

  def signer(name)
    CISigning.new(state_file: File.join(@root, "#{name}.json"), shared_root: @root, password: 'shared-test-password')
  end

  def test_shared_keychain_has_independent_registrations_without_persisting_password
    a, b = signer('a'), signer('b')
    assert_equal a.path, b.path
    refute_equal a.registration_path, b.registration_path
    refute_includes File.read(File.join(@root, 'a.json')), a.password
    assert_equal({ keychain_name: a.path, keychain_password: a.password }, a.match_options)
    CISigning.stub(:security, @security) do
      a.create
      b.create
      assert_equal 1, @commands.count { |args| args.first == 'create-keychain' }
      assert_equal 2, @commands.count { |args| args.first == 'unlock-keychain' }
      assert_equal 0o700, File.stat(File.dirname(a.path)).mode & 0o777
      assert_equal 0o600, File.stat(a.registration_path).mode & 0o777
      # The lifetime registrations do not hold the setup/cleanup lock.
      CISigning.with_lock { assert File.file?(b.registration_path) }
    end
  end

  def test_cleanup_releases_only_this_job_until_the_last_registration
    a, b = signer('a'), signer('b')
    CISigning.stub(:security, @security) do
      a.create
      b.create
      @keychains << '/another/keychain-db'
      a.cleanup
      a.cleanup
      refute File.exist?(a.registration_path)
      assert File.exist?(b.registration_path)
      assert File.exist?(b.path)
      assert_includes @keychains, b.path
      assert_equal ['A' * 40], b.identities
      b.cleanup
      refute File.exist?(b.path)
      assert_equal ['/Users/ci/Library/Keychains/login.keychain-db', '/another/keychain-db'], @keychains
      assert_equal 1, @commands.count { |args| args.first == 'delete-keychain' }
    end
    refute @commands.any? { |args| args.first == 'default-keychain' && args.include?('-s') }
  end

  def test_import_failure_does_not_remove_another_jobs_identity
    a, b = signer('a'), signer('b')
    CISigning.stub(:security, @security) do
      a.create
      b.create
      assert_raises(RuntimeError) { b.install { raise 'import failed' } }
      b.cleanup
      assert File.file?(a.path)
      assert File.file?(a.registration_path)
      a.cleanup
      refute File.exist?(a.path)
    end
  end

  def test_partial_creation_can_be_cleaned
    a = signer('a')
    CISigning.stub(:security, @security) do
      @fail_create = true
      assert_raises(RuntimeError) { a.create }
      a.cleanup
      assert_equal ['/Users/ci/Library/Keychains/login.keychain-db'], @keychains
      refute File.exist?(File.join(@root, 'a.json'))
    end
  end

  def test_cleanup_failure_retains_registration_and_state_for_retry
    a = signer('a')
    CISigning.stub(:security, @security) { a.create }
    CISigning.stub(:security, ->(*) { raise 'simulated failure' }) do
      assert_raises(RuntimeError) { a.cleanup }
    end
    assert File.exist?(File.join(@root, 'a.json'))
    assert File.exist?(a.registration_path)
    CISigning.stub(:security, @security) { a.cleanup }
    refute File.exist?(File.join(@root, 'a.json'))
  end

  def test_registration_is_not_expired_while_another_job_is_still_running
    a, b = signer('a'), signer('b')
    CISigning.stub(:security, @security) do
      a.create
      b.create
      File.utime(Time.at(0), Time.at(0), b.registration_path)
      a.cleanup
      assert File.file?(b.path)
      b.cleanup
      refute File.exist?(b.path)
    end
  end

  def test_refuses_to_replace_existing_state
    signer('a')
    assert_raises(RuntimeError) { signer('a') }
  end

  def test_cleanup_rejects_arbitrary_paths_and_symlinks
    state = File.join(@root, 'state.json')
    File.write(state, JSON.generate('directory' => @root, 'registration' => 'a' * 32))
    assert_raises(RuntimeError) { CISigning.cleanup(state_file: state) }
    link = File.join(@root, CISigning::DIRECTORY_NAME)
    File.symlink(@root, link)
    File.write(state, JSON.generate('directory' => link, 'registration' => 'a' * 32))
    assert_raises(RuntimeError) { CISigning.cleanup(state_file: state) }
    File.write(state, JSON.generate('directory' => link, 'registration' => '../unrelated'))
    assert_raises(RuntimeError) { CISigning.cleanup(state_file: state) }
  end

  def test_signing_flags_preserve_paths_with_spaces_and_shell_characters
    directory = File.join(@root, 'spaces and $variables')
    Dir.mkdir(directory)
    a = CISigning.new(state_file: File.join(@root, 'a.json'), shared_root: directory, password: 'test')
    assignment = Shellwords.split(a.xcargs)
    assert_equal 1, assignment.length
    assert_equal ['--keychain', a.path], Shellwords.split(assignment.first.delete_prefix('OTHER_CODE_SIGN_FLAGS='))
  end

  def test_import_is_followed_by_private_key_permissions_and_unlock
    a = signer('a')
    CISigning.stub(:security, @security) { a.install { @commands << ['import'] } }
    assert_equal [
      ['import'],
      ['set-key-partition-list', '-S', 'apple-tool:,apple:,codesign:', '-s', '-k', a.password, a.path],
      ['unlock-keychain', '-p', a.password, a.path]
    ], @commands
  end

  def test_partition_failure_stops_signing_preparation
    a = signer('a')
    calls = []
    CISigning.stub(:security, lambda { |*args| calls << args.first; raise 'partition failed' }) do
      assert_raises(RuntimeError) { a.install {} }
    end
    assert_equal ['set-key-partition-list'], calls
  end

  def test_probe_uses_shared_identity_and_removes_its_copy
    a = signer('a')
    probe = nil
    capture = lambda do |*args|
      probe = args.last
      assert File.file?(probe)
      assert_equal ['/usr/bin/codesign', '--force', '--sign', 'A' * 40, '--keychain', a.path,
                    '--timestamp=none', probe], args
      ['', Struct.new(:success?).new(true)]
    end
    CISigning.stub(:security, @security) do
      a.create
      Open3.stub(:capture2e, capture) { a.verify_signing_access }
    end
    refute File.exist?(probe)
  end

  def test_probe_rejects_an_identity_whose_private_key_cannot_sign
    a = signer('a')
    CISigning.stub(:security, @security) do
      a.create
      Open3.stub(:capture2e, ['errSecInternalComponent', Struct.new(:success?).new(false)]) do
        error = assert_raises(RuntimeError) { a.verify_signing_access }
        assert_includes error.message, 'Signing preflight failed: errSecInternalComponent'
      end
    end
    assert_empty Dir[File.join(File.dirname(a.path), 'signing-probe-*')]
  end

  def test_other_process_registration_survives_cleanup
    ready_read, ready_write = IO.pipe
    continue_read, continue_write = IO.pipe
    a, b = signer('a'), signer('b')
    CISigning.stub(:security, @security) do
      a.create
      pid = fork do
        ready_read.close
        continue_write.close
        b.create
        ready_write.puts('ready')
        continue_read.gets
        exit! 1 unless File.file?(b.path) && File.file?(b.registration_path)
        b.cleanup
        exit! 0
      end
      ready_write.close
      continue_read.close
      assert_equal "ready\n", ready_read.gets
      a.cleanup
      assert File.file?(b.path)
      continue_write.puts('continue')
      assert Process.wait2(pid).last.success?
      refute File.exist?(b.path)
    end
  ensure
    [ready_read, ready_write, continue_read, continue_write].each { |io| io.close unless io.closed? }
  end
end
