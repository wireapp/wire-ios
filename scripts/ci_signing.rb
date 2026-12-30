# frozen_string_literal: true

# Workflow fallback must work even when Fastlane or Bundler cannot start.

abort 'Usage: ruby scripts/ci_signing.rb cleanup' unless ARGV == ['cleanup']
state = File.expand_path('../fastlane/.post_build/signing-keychain.json', __dir__)
exit unless File.exist?(state)

require_relative '../.ci-plugins/shared_keychain/lib/fastlane/plugin/shared_keychain/lease'
SharedKeychain::Lease.cleanup(state_file: state)
