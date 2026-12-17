#!/usr/bin/env ruby
# Wire
# Copyright (C) 2026 Wire Swiss GmbH
# SPDX-License-Identifier: GPL-3.0-or-later

require 'yaml'
require 'open3'
require 'net/http'
require 'fileutils'
require 'timeout'

# Port zero lets the kernel allocate a port without a check-then-bind race.
# Discover only this child's listener, never a service left by another job.
module Testservice
  def self.start(command:, config:, directory:, timeout: 90)
    directory = File.expand_path(directory)
    FileUtils.mkdir_p(directory)
    settings = YAML.safe_load(File.read(config))
    settings['server']['applicationConnectors'] = [{ 'type' => 'http', 'port' => 0, 'bindHost' => '127.0.0.1' }]
    settings['server']['adminConnectors'] = []
    config_path = File.join(directory, 'config.yml')
    File.write(config_path, YAML.dump(settings))
    pid = Process.spawn(*command, 'server', config_path, chdir: directory,
                        out: File.join(directory, 'testservice.log'), err: [:child, :out])
    File.write(File.join(directory, 'testservice.pid'), pid.to_s)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    begin
      loop do
        raise 'Testservice exited before becoming ready' if Process.waitpid(pid, Process::WNOHANG)
        listeners, = Open3.capture2('/usr/sbin/lsof', '-nP', '-a', '-p', pid.to_s, '-iTCP', '-sTCP:LISTEN', '-Fn')
        ports = listeners.scan(/^n127\.0\.0\.1:(\d+)$/).flatten.uniq
        if ports.length == 1
          url = "http://127.0.0.1:#{ports.first}"
          begin
            uri = URI("#{url}/api/v1/instances")
            http = Net::HTTP.new(uri.host, uri.port, nil)
            http.open_timeout = 1
            http.read_timeout = 1
            if http.get(uri.request_uri).is_a?(Net::HTTPSuccess)
              File.write(File.join(directory, 'testservice.url'), url)
              Process.detach(pid)
              return url
            end
          rescue IOError, SystemCallError, Timeout::Error
            # The listener can exist before the application is ready.
          end
        end
        raise 'Testservice readiness timed out' if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
        sleep 0.2
      end
    rescue Exception
      begin
        unless Process.waitpid(pid, Process::WNOHANG)
          Process.kill('TERM', pid)
          waiter = Process.detach(pid)
          unless waiter.join(5)
            Process.kill('KILL', pid)
            waiter.join
          end
        end
      rescue Errno::ECHILD, Errno::ESRCH
        # The child exited before cleanup.
      end
      FileUtils.rm_f(File.join(directory, 'testservice.pid'))
      raise
    end
  end
end

if $PROGRAM_NAME == __FILE__
  jar, config, directory = ARGV
  abort 'Usage: start_testservice.rb JAR CONFIG STATE_DIRECTORY' unless directory
  puts Testservice.start(command: ['java', '-jar', File.expand_path(jar)], config: config, directory: directory)
end
