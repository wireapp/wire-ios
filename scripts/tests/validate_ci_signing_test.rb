# frozen_string_literal: true

require 'minitest/autorun'
require_relative '../validate_ci_signing'

class SigningValidationTest < Minitest::Test
  def setup
    @old_env = ENV.to_h
    ENV['SIGNING_VALIDATION_ROLE'] = 'a'
    ENV['RUNNER_NAME'] = 'runner-a'
    ENV['GITHUB_SHA'] = 'same-commit'
    ENV['GITHUB_RUN_ID'] = SecureRandom.random_number(10**15).to_s
    ENV['GITHUB_RUN_ATTEMPT'] = '1'
    @directory = "/private/tmp/wire-signing-validation-#{Process.uid}-#{ENV.fetch('GITHUB_RUN_ID')}-1"
    @reports = Dir.mktmpdir('validation-test-')
    @baseline = { 'default' => 'login', 'unrelated_keychains' => ['login'] }
    @a = SigningValidation.new(baseline: @baseline, report_directory: File.join(@reports, 'a'))
  end

  def teardown
    ENV.replace(@old_env)
    FileUtils.remove_entry(@directory) if File.directory?(@directory)
    FileUtils.remove_entry(@reports)
  end

  def peer
    ENV['SIGNING_VALIDATION_ROLE'] = 'b'
    ENV['RUNNER_NAME'] = 'runner-b'
    SigningValidation.new(baseline: @baseline, report_directory: File.join(@reports, 'b'))
  end

  def test_rendezvous_requires_same_host_account_commit_and_distinct_runners
    b = peer
    b.record('ready', 'keychain' => '/unique/b')
    assert_equal '/unique/b', @a.wait_for_peer('ready', timeout: 0)['keychain']
    %w[host uid commit runner].each do |key|
      value = key == 'runner' ? 'runner-a' : 'different'
      b.record('ready', key => value)
      assert_raises(RuntimeError) { @a.wait_for_peer('ready', timeout: 0) }
    end
  end

  def test_peer_failure_and_timeout_are_errors_not_success
    assert_raises(RuntimeError) { @a.wait_for_peer('ready', timeout: 0) }
    peer.record('failed')
    error = assert_raises(RuntimeError) { @a.wait_for_peer('cleaned', timeout: 0) }
    assert_match(/failed signing validation/, error.message)
  end

  def test_checkpoint_rejects_shared_state_changes
    CISigning.stub(:snapshot, @baseline) { @a.checkpoint('prepared') }
    assert File.file?(File.join(@reports, 'a', 'prepared.json'))
    CISigning.stub(:snapshot, @baseline.merge('default' => 'different')) do
      assert_raises(RuntimeError) { @a.checkpoint('passed') }
    end
    refute File.exist?(File.join(@reports, 'a', 'passed.json'))
  end

  def test_verification_rejects_missing_identity_or_ipa
    assert_raises(RuntimeError) { @a.verify_ipa('/missing.ipa', []) }
    assert_raises(RuntimeError) { @a.verify_ipa('/missing.ipa', ['A' * 40]) }
  end
  def test_verifies_app_and_extension_and_checks_their_signing_certificate
    certificate = OpenSSL::X509::Certificate.new
    key = OpenSSL::PKey::RSA.new(1024)
    certificate.serial = 1
    certificate.subject = certificate.issuer = OpenSSL::X509::Name.parse('/CN=Test signer')
    certificate.public_key = key.public_key
    certificate.not_before = Time.now
    certificate.not_after = Time.now + 60
    certificate.sign(key, OpenSSL::Digest::SHA256.new)
    fingerprint = OpenSSL::Digest::SHA1.hexdigest(certificate.to_der).upcase
    ipa = File.join(@reports, 'test.ipa')
    File.write(ipa, 'fixture')
    verified = []
    command = lambda do |*args|
      if args.first == '/usr/bin/ditto'
        FileUtils.mkdir_p(File.join(args.last, 'Payload', 'Test.app', 'PlugIns', 'Extension.appex'))
      elsif args.include?('--verify')
        assert_includes args, '--strict'
        verified << File.basename(args.last)
      else
        assert_equal '--display', args[1]
        prefix = args.fetch(2).delete_prefix('--extract-certificates=')
        refute_equal args[2], prefix, 'codesign requires = for an optional prefix argument'
        File.binwrite("#{prefix}0", certificate.to_der)
      end
    end
    @a.stub(:run, command) { @a.verify_ipa(ipa, [fingerprint]) }
    assert_equal ['Test.app', 'Extension.appex'], verified
    report = JSON.parse(File.read(File.join(@reports, 'a', 'verified.json')))
    assert_equal verified, report.fetch('bundles')
    @a.stub(:run, command) do
      error = assert_raises(RuntimeError) { @a.verify_ipa(ipa, ['0' * 40]) }
      assert_match(/Unexpected signing identity/, error.message)
    end
  end

  def test_command_failure_includes_the_verification_error
    status = Struct.new(:success?, :exitstatus).new(false, 1)
    Open3.stub(:capture2e, ['invalid signature', status]) do
      error = assert_raises(RuntimeError) { @a.run('/usr/bin/codesign', '--verify', 'test.app') }
      assert_includes error.message, 'codesign failed (1): invalid signature'
    end
  end

end
