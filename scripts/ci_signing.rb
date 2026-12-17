# frozen_string_literal: true

require 'fileutils'
require 'json'
require 'open3'
require 'securerandom'
require 'shellwords'
require 'tmpdir'

# Manages one signing keychain for concurrent CI jobs sharing a macOS account.
# The first job creates the keychain. Each job registers before signing and
# releases its registration after export or on failure. The last job deletes
# the keychain. Setup and cleanup take a lock, so builds can run concurrently.
class CISigning
  STATE_FILE = File.expand_path('../fastlane/.post_build/signing-keychain.json', __dir__)
  DIRECTORY_NAME = "wire-ci-signing-#{Process.uid}"

  attr_reader :path, :password, :registration_path

  def initialize(state_file: STATE_FILE, shared_root: '/private/tmp', password: ENV.fetch('KEYCHAIN_PASSWORD'))
    @state_file = state_file
    raise "Signing state already exists: #{state_file}; run signing cleanup first" if File.exist?(state_file)
    raise 'A shared signing keychain password is required' if password.empty?

    @directory = File.join(File.realpath(shared_root), DIRECTORY_NAME)
    @path = File.join(@directory, 'distribution.keychain-db')
    @password = password
    registration = SecureRandom.hex(16)
    @registration_path = File.join(@directory, "registration-#{registration}")
    puts "::add-mask::#{password}" if ENV['GITHUB_ACTIONS'] == 'true'
    FileUtils.mkdir_p(File.dirname(state_file))
    File.write(state_file, JSON.generate('directory' => @directory, 'registration' => registration), mode: 'wx', perm: 0o600)
  end

  def create
    self.class.with_lock do
      begin
        Dir.mkdir(@directory, 0o700)
      rescue Errno::EEXIST
        # Another job may already be using the shared keychain.
      end
      self.class.validate_directory(@directory)
      File.write(registration_path, '', mode: 'wx', perm: 0o600)
      self.class.security('create-keychain', '-p', password, path) unless File.exist?(path)
      self.class.security('list-keychains', '-d', 'user', '-s', *(self.class.search_list | [path]))
      self.class.security('unlock-keychain', '-p', password, path)
      self.class.security('set-keychain-settings', path)
    end
  end

  def match_options
    { keychain_name: path, keychain_password: password }
  end

  def install
    self.class.with_lock do
      # Serialize Match's check/import so two jobs cannot import the same identity at once.
      yield
      prepare_for_signing
    end
  end

  def prepare_for_signing
    self.class.security('set-key-partition-list', '-S', 'apple-tool:,apple:,codesign:', '-s', '-k', password, path)
    self.class.security('unlock-keychain', '-p', password, path)
  end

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
    with_lock do
      return unless File.exist?(state_file)

      state = JSON.parse(File.read(state_file))
      directory = state.fetch('directory')
      registration = state.fetch('registration')
      raise 'Invalid signing registration' unless /\A[0-9a-f]{32}\z/.match?(registration)
      validate_directory(directory)
      registration_path = File.join(directory, "registration-#{registration}")
      others = Dir[File.join(directory, 'registration-*')] - [registration_path]
      if others.empty?
        path = File.join(directory, 'distribution.keychain-db')
        current = search_list
        security('list-keychains', '-d', 'user', '-s', *(current - [path])) if current.include?(path)
        security('delete-keychain', path) if File.exist?(path)
      end
      # Retain this registration and state if keychain deletion fails, allowing cleanup to retry.
      File.delete(registration_path) if File.exist?(registration_path)
      Dir.rmdir(directory) if File.directory?(directory) && Dir.empty?(directory)
      File.delete(state_file)
    end
  end

  def self.validate_directory(directory)
    raise 'Invalid signing directory' unless File.basename(directory) == DIRECTORY_NAME &&
      File.expand_path(directory) == directory
    return unless File.exist?(directory) || File.symlink?(directory)

    stat = File.lstat(directory)
    raise 'Signing directory is not private or owned by this user' unless stat.directory? &&
      stat.uid == Process.uid && (stat.mode & 0o077).zero? && File.realpath(directory) == directory
  end

  def self.search_list
    Shellwords.split(security('list-keychains', '-d', 'user'))
  end

  def self.snapshot
    with_lock do
      {
        'default' => security('default-keychain', '-d', 'user').strip,
        'unrelated_keychains' => search_list.reject { |path| File.dirname(path) == "/private/tmp/#{DIRECTORY_NAME}" }
      }
    end
  end

  def self.with_lock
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
    # Failed password operations may include secrets; never echo arguments or output.
    raise "security #{args.first} failed (#{status.exitstatus})" unless status.success?

    output
  end
end

if $PROGRAM_NAME == __FILE__
  abort 'Usage: ruby scripts/ci_signing.rb cleanup' unless ARGV == ['cleanup']
  CISigning.cleanup
end
