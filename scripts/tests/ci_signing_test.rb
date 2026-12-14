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
        # Model native registration as well as Fastlane's explicit registration.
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
    CISigning.new(state_file: File.join(@root, "#{name}.json"), temp_root: @root)
  end

  def test_unique_keychains_and_passwords_without_persisting_secrets
    a = signer('a')
    b = signer('b')
    refute_equal a.path, b.path
    refute_equal File.basename(a.path), File.basename(b.path)
    refute_equal a.password, b.password
    assert_equal 0o700, File.stat(File.dirname(a.path)).mode & 0o777
    refute_includes File.read(File.join(@root, 'a.json')), a.password
    assert_equal({ keychain_name: a.path, keychain_password: a.password }, a.match_options)
  end

  def test_prepare_configures_and_unlocks_only_the_owned_keychain
    a = signer('a')
    CISigning.stub(:security, @security) { a.prepare_for_signing }
    assert_equal [
      ['set-key-partition-list', '-S', 'apple-tool:,apple:,codesign:', '-s', '-k', a.password, a.path],
      ['unlock-keychain', '-p', a.password, a.path]
    ], @commands
  end

  def test_partition_failure_stops_signing_preparation
    a = signer('a')
    calls = []
    CISigning.stub(:security, lambda { |*args| calls << args.first; raise 'partition failed' }) do
      assert_raises(RuntimeError) { a.prepare_for_signing }
    end
    assert_equal ['set-key-partition-list'], calls
  end

  def test_probe_uses_own_identity_and_removes_its_copy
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
      Open3.stub(:capture2e, capture) { a.verify_signing_access }
    end
    refute File.exist?(probe)
  end

  def test_probe_rejects_an_identity_whose_private_key_cannot_sign
    a = signer('a')
    CISigning.stub(:security, @security) do
      Open3.stub(:capture2e, ['errSecInternalComponent', Struct.new(:success?).new(false)]) do
        error = assert_raises(RuntimeError) { a.verify_signing_access }
        assert_includes error.message, 'Signing preflight failed: errSecInternalComponent'
      end
    end
    assert_empty Dir[File.join(File.dirname(a.path), 'signing-probe-*')]
  end

  def test_cleanup_preserves_peer_and_new_unrelated_keychains
    a = signer('a')
    b = signer('b')
    CISigning.stub(:security, @security) do
      before = CISigning.snapshot
      a.create
      b.create
      assert_equal before, CISigning.snapshot
      @keychains << '/another/keychain-db'
      a.cleanup
      a.cleanup # Workflow fallback after lane cleanup is harmless.
      assert_equal [before['unrelated_keychains'].first, b.path, '/another/keychain-db'], @keychains
      assert File.exist?(b.path)
      refute File.exist?(a.path)
      assert_equal ['A' * 40], b.identities
      b.cleanup
      assert_equal [before['unrelated_keychains'].first, '/another/keychain-db'], @keychains
    end
    refute @commands.any? { |args| args.first == 'default-keychain' && args.include?('-s') }
  end

  def test_partial_creation_can_be_cleaned_without_touching_another_job
    a = signer('a')
    CISigning.stub(:security, @security) do
      @fail_create = true
      assert_raises(RuntimeError) { a.create }
      a.cleanup
      assert_equal ['/Users/ci/Library/Keychains/login.keychain-db'], @keychains
      refute File.exist?(File.join(@root, 'a.json'))
    end
  end

  def test_cleanup_failure_retains_state_for_retry
    a = signer('a')
    CISigning.stub(:security, @security) { a.create }
    CISigning.stub(:security, ->(*) { raise 'simulated failure' }) do
      assert_raises(RuntimeError) { a.cleanup }
    end
    assert File.exist?(File.join(@root, 'a.json'))
    CISigning.stub(:security, @security) { a.cleanup }
    refute File.exist?(File.join(@root, 'a.json'))
  end

  def test_refuses_to_replace_existing_state
    a = signer('a')
    assert_raises(RuntimeError) { signer('a') }
    assert_equal File.dirname(a.path), JSON.parse(File.read(File.join(@root, 'a.json')))['directory']
  end

  def test_cleanup_rejects_unowned_paths_and_symlinks
    state = File.join(@root, 'state.json')
    File.write(state, JSON.generate('directory' => @root))
    assert_raises(RuntimeError) { CISigning.cleanup(state_file: state) }
    link = File.join(@root, 'wire-ci-signing-link')
    File.symlink(@root, link)
    File.write(state, JSON.generate('directory' => link))
    assert_raises(RuntimeError) { CISigning.cleanup(state_file: state) }
  end

  def test_signing_flags_preserve_paths_with_spaces_and_shell_characters
    directory = File.join(@root, 'spaces and $variables')
    Dir.mkdir(directory)
    a = CISigning.new(state_file: File.join(@root, 'a.json'), temp_root: directory)
    assignment = Shellwords.split(a.xcargs)
    assert_equal 1, assignment.length
    assert_equal ['--keychain', a.path], Shellwords.split(assignment.first.delete_prefix('OTHER_CODE_SIGN_FLAGS='))
  end

  def test_host_lock_serializes_separate_processes
    counter = File.join(@root, 'counter')
    File.write(counter, '0')
    children = 2.times.map do
      fork do
        3.times do
          CISigning.with_lock do
            previous = File.read(counter).to_i
            sleep 0.01
            File.write(counter, (previous + 1).to_s)
          end
        end
        exit! 0
      end
    end
    children.each { |pid| assert Process.wait2(pid).last.success? }
    assert_equal '6', File.read(counter)
  end
end
