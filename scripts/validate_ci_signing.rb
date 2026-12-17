# frozen_string_literal: true

require_relative '../.ci-plugins/shared_keychain/lib/fastlane/plugin/shared_keychain/lease'
require 'tmpdir'
class SharedKeychain::Lease
  DIRECTORY_NAME = "wire-ci-signing-#{Process.uid}"
  def verify_signing_access
    identity = identities.first
    raise 'No signing identity in the shared keychain' unless identity

    Dir.mktmpdir('signing-probe-', @directory) do |directory|
      executable = File.join(directory, 'probe')
      FileUtils.cp('/usr/bin/true', executable)
      output, status = Open3.capture2e('/usr/bin/codesign', '--force', '--sign', identity,
                                      '--keychain', path, '--timestamp=none', executable)
      raise "Signing preflight failed: #{output.strip}" unless status.success?
    end
  end
  def identities
    self.class.security('find-identity', '-v', '-p', 'codesigning', path).scan(/\b[0-9A-F]{40}\b/).uniq
  end
  def self.snapshot
    with_lock do
      {
        'default' => security('default-keychain', '-d', 'user').strip,
        'unrelated_keychains' => search_list.reject { |path| File.dirname(path) == "/private/tmp/#{DIRECTORY_NAME}" }
      }
    end
  end
end
require 'openssl'
require 'socket'
require 'time'

# A archives/exports/cleans up while B archives, then B exports after A's cleanup.
class SigningValidation
  attr_reader :role

  def initialize(baseline:, report_directory: File.expand_path('../fastlane/.post_build/signing-validation', __dir__))
    @role = ENV.fetch('SIGNING_VALIDATION_ROLE')
    raise 'Validation role must be a or b' unless %w[a b single].include?(role)

    run = ENV.fetch('GITHUB_RUN_ID')
    attempt = ENV.fetch('GITHUB_RUN_ATTEMPT')
    raise 'Invalid validation run ID' unless /\A\d+\z/.match?(run) && /\A\d+\z/.match?(attempt)

    @directory = "/private/tmp/wire-signing-validation-#{Process.uid}-#{run}-#{attempt}"
    begin
      Dir.mkdir(@directory, 0o700)
    rescue Errno::EEXIST
      # The other runner creates the same rendezvous directory.
    end
    stat = File.lstat(@directory)
    raise 'Invalid validation directory' unless stat.directory? && stat.uid == Process.uid && (stat.mode & 0o077).zero?

    @baseline = baseline
    @report_directory = report_directory
    FileUtils.mkdir_p(report_directory)
    @metadata = {
      'host' => Socket.gethostname, 'uid' => Process.uid, 'runner' => ENV.fetch('RUNNER_NAME'),
      'commit' => ENV.fetch('GITHUB_SHA'), 'role' => role
    }
  end

  def record(stage, extra = {})
    report = @metadata.merge(extra).merge('stage' => stage, 'time' => Time.now.utc.iso8601(6))
    data = JSON.pretty_generate(report)
    File.write(File.join(@report_directory, "#{stage}.json"), data)
    destination = File.join(@directory, "#{role}-#{stage}.json")
    temporary = "#{destination}.#{Process.pid}.tmp"
    File.write(temporary, data, mode: 'wx', perm: 0o600)
    File.rename(temporary, destination)
    puts "Signing validation #{role}: #{stage}"
    report
  end

  def wait_for_peer(stage, timeout: 3600)
    peer = role == 'a' ? 'b' : 'a'
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    loop do
      raise "Runner #{peer} failed signing validation" if File.exist?(File.join(@directory, "#{peer}-failed.json"))
      path = File.join(@directory, "#{peer}-#{stage}.json")
      if File.exist?(path)
        report = JSON.parse(File.read(path))
        unless %w[host uid commit].all? { |key| report.fetch(key) == @metadata.fetch(key) } &&
               report.fetch('runner') != @metadata.fetch('runner')
          raise 'Validation requires distinct runners on the same host/account and commit'
        end
        return report
      end
      raise "Timed out waiting for runner #{peer}: #{stage}; check runner labels, host and account" if
        Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

      sleep 5
    end
  end

  def checkpoint(stage)
    current = SharedKeychain::Lease.snapshot
    raise "Shared keychain state changed at #{stage}" unless current == @baseline

    record(stage, 'keychain_state' => current)
  end

  def verify_ipa(ipa, identities)
    raise 'No signing identities in the shared keychain' if identities.empty?
    raise "IPA not found: #{ipa}" unless File.file?(ipa)

    bundles = []
    Dir.mktmpdir('wire-signature-check-') do |directory|
      run('/usr/bin/ditto', '-x', '-k', ipa, directory)
      apps = Dir[File.join(directory, 'Payload', '*.app')]
      raise 'Expected one application in exported IPA' unless apps.length == 1

      bundles = apps + Dir[File.join(apps.first, '**', '*.appex')]
      bundles.each_with_index do |bundle, index|
        run('/usr/bin/codesign', '--verify', '--deep', '--strict', bundle)
        prefix = File.join(directory, "certificate-#{index}-")
        run('/usr/bin/codesign', '--display', "--extract-certificates=#{prefix}", bundle)
        certificate = OpenSSL::X509::Certificate.new(File.binread("#{prefix}0"))
        fingerprint = OpenSSL::Digest::SHA1.hexdigest(certificate.to_der).upcase
        raise "Unexpected signing identity: #{File.basename(bundle)}" unless identities.include?(fingerprint)
      end
    end
    record('verified', 'bundles' => bundles.map { |path| File.basename(path) })
  end

  def run(*command)
    output, status = Open3.capture2e(*command)
    raise "#{File.basename(command.first)} failed (#{status.exitstatus}): #{output.strip}" unless status.success?
  end
end

if $PROGRAM_NAME == __FILE__
  abort 'Usage: ruby scripts/validate_ci_signing.rb failed' unless ARGV == ['failed']
  SigningValidation.new(baseline: nil).record('failed')
end
