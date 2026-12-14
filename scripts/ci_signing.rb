# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'open3'
require 'securerandom'
require 'shellwords'
require 'tmpdir'

# Only keychain registration/removal is serialized; certificate import and builds run concurrently.
class CISigning
  STATE_FILE = File.expand_path('../fastlane/.post_build/signing-keychain.json', __dir__)
  PREFIX = 'wire-ci-signing-'

  attr_reader :path, :password

  def initialize(state_file: STATE_FILE, temp_root: ENV.fetch('RUNNER_TEMP', Dir.tmpdir))
    @state_file = state_file
    raise "Signing state already exists: #{state_file}; run signing cleanup first" if File.exist?(state_file)

    @directory = File.realpath(Dir.mktmpdir(PREFIX, temp_root))
    @path = File.join(@directory, 'distribution.keychain-db')
    @password = SecureRandom.hex(32)
    puts "::add-mask::#{password}" if ENV['GITHUB_ACTIONS'] == 'true'
    FileUtils.mkdir_p(File.dirname(state_file))
    File.write(state_file, JSON.generate('directory' => @directory), mode: 'wx', perm: 0o600)
  end

  def create
    self.class.with_lock do
      self.class.security('create-keychain', '-p', password, path)
      # Some macOS versions register new keychains themselves. Merge the current list, never a saved snapshot.
      self.class.security('list-keychains', '-d', 'user', '-s', *(self.class.search_list | [path]))
    end
    self.class.security('unlock-keychain', '-p', password, path)
    self.class.security('set-keychain-settings', path)
  end

  def match_options
    { keychain_name: path, keychain_password: password }
  end

  def prepare_for_signing
    # Match can log partition-list errors without failing. Configure the imported private key explicitly.
    self.class.security('set-key-partition-list', '-S', 'apple-tool:,apple:,codesign:', '-s', '-k', password, path)
    self.class.security('unlock-keychain', '-p', password, path)
  end

  def signing_diagnostics
    output, status = Open3.capture2e('/usr/bin/xcrun', 'swift', File.join(__dir__, 'signing_diagnostics.swift'), path)
    puts output.lines.grep(/^Signing diagnostic:/) if status.success?
    acl, acl_status = Open3.capture2e('/usr/bin/security', 'dump-keychain', '-a', path)
    puts "Signing diagnostic: acl_read=#{acl_status.success?}, codesign_acl=#{acl.include?('/usr/bin/codesign')}, apple_partition=#{acl.include?('apple:')}"
  end

  def verify_signing_access

    identity = identities.first
    raise 'No signing identity in this job’s keychain' unless identity

    Dir.mktmpdir('signing-probe-', @directory) do |directory|
      executable = File.join(directory, 'probe')
      FileUtils.cp('/usr/bin/true', executable)
      output, status = Open3.capture2e('/usr/bin/codesign', '--force', '--sign', identity,
                                      '--keychain', path, '--timestamp=none', executable)
      unless status.success?
        logs, log_status = Open3.capture2e('/usr/bin/log', 'show', '--last', '1m', '--style', 'json',
                                         '--predicate', 'process == "codesign" OR process == "securityd"')
        if log_status.success?
          events = JSON.parse(logs)
          messages = events.filter_map { |event| event['eventMessage'] }.join("\n")
          codes = messages.scan(/CSSMERR_[A-Z_]+|errSec[A-Za-z]+|(?<!\d)-\d{4,}/).uniq.sort
          puts "Signing diagnostic: error_codes=#{codes.join(',')}"
        end
        self.class.security('unlock-keychain', '-p', password, path)
        retry_output, retry_status = Open3.capture2e('/usr/bin/codesign', '--force', '--sign', identity,
                                                    '--keychain', path, '--timestamp=none', executable)
        puts "Signing diagnostic: immediate_unlock_retry=#{retry_status.success?}"
        raise "Signing preflight failed: #{output.strip}" unless retry_status.success?
      end

    end
  end

  def xcargs
    "OTHER_CODE_SIGN_FLAGS=#{Shellwords.escape("--keychain #{Shellwords.escape(path)}")}"
  end

  def identities
    self.class.security('find-identity', '-v', '-p', 'codesigning', path).scan(/\b[0-9A-F]{40}\b/).uniq
  end

  def cleanup
    self.class.cleanup(state_file: @state_file)
  end

  def self.cleanup(state_file: STATE_FILE)
    return unless File.exist?(state_file)

    directory = JSON.parse(File.read(state_file)).fetch('directory')
    # Never accept an arbitrary keychain path from a stale or edited state file.
    raise 'Invalid signing directory' unless File.basename(directory).start_with?(PREFIX)
    if File.exist?(directory)
      stat = File.lstat(directory)
      raise 'Signing directory is not private or owned by this user' unless stat.directory? &&
        stat.uid == Process.uid && (stat.mode & 0o077).zero?
      raise 'Signing directory contains a symlink' unless File.realpath(directory) == File.expand_path(directory)
    end
    path = File.join(directory, 'distribution.keychain-db')
    with_lock do
      current = search_list
      security('list-keychains', '-d', 'user', '-s', *(current - [path])) if current.include?(path)
      security('delete-keychain', path) if File.exist?(path)
    end
    FileUtils.remove_entry(directory) if File.directory?(directory)
    File.delete(state_file)
  end

  def self.search_list
    Shellwords.split(security('list-keychains', '-d', 'user'))
  end

  def self.snapshot
    with_lock do
      {
        'default' => security('default-keychain', '-d', 'user').strip,
        'unrelated_keychains' => search_list.reject { |path| File.basename(File.dirname(path)).start_with?(PREFIX) }
      }
    end
  end

  def self.with_lock
    # /tmp is shared by runners using the same account, unlike RUNNER_TEMP.
    lock_path = "/private/tmp/wire-ci-keychains-#{Process.uid}.lock"
    File.open(lock_path, File::RDWR | File::CREAT | File::NOFOLLOW, 0o600) do |lock|
      raise 'Invalid signing lock owner' unless lock.stat.uid == Process.uid
      lock.flock(File::LOCK_EX)
      yield
    ensure
      lock.flock(File::LOCK_UN)
    end
  end

  def self.security(*args)
    output, status = Open3.capture2e('/usr/bin/security', *args)
    # Do not echo arguments or output: failed password operations can contain secrets.
    raise "security #{args.first} failed (#{status.exitstatus})" unless status.success?

    output
  end
end

if $PROGRAM_NAME == __FILE__
  abort 'Usage: ruby scripts/ci_signing.rb cleanup' unless ARGV == ['cleanup']
  CISigning.cleanup
end
