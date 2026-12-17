require 'minitest/autorun'
require 'tmpdir'
require 'rbconfig'
require_relative '../start_testservice'

class StartTestserviceTest < Minitest::Test
  def test_concurrent_services_have_separate_ports_and_state
    Dir.mktmpdir do |root|
      fake = File.join(root, 'service.rb')
      File.write(fake, <<~'RUBY')
        require 'socket'
        require 'yaml'
        config = YAML.safe_load(File.read(ARGV.last))
        abort unless config['server']['adminConnectors'] == []
        connector = config['server']['applicationConnectors'].first
        server = TCPServer.new(connector['bindHost'], connector['port'])
        File.write('owned-state', Process.pid.to_s)
        loop do
          client = server.accept
          client.gets
          client.write("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n[]")
          client.close
        end
      RUBY
      directories = %w[first second].map { |name| File.join(root, name) }
      begin
        urls = directories.map do |directory|
          Thread.new do
            Testservice.start(command: [RbConfig.ruby, fake], config: config_path, directory: directory, timeout: 10)
          end
        end.map(&:value)
        refute_equal urls[0], urls[1]
        pids = directories.map { |directory| File.read(File.join(directory, 'testservice.pid')).to_i }
        directories.zip(pids).each do |directory, pid|
          assert_equal pid.to_s, File.read(File.join(directory, 'owned-state'))
        end
        Process.kill('TERM', pids.first)
        assert_equal '[]', Net::HTTP.get(URI("#{urls.last}/api/v1/instances"))
      ensure
        directories.each do |directory|
          path = File.join(directory, 'testservice.pid')
          Process.kill('TERM', File.read(path).to_i) if File.exist?(path)
        rescue Errno::ESRCH
        end
      end
    end
  end

  def test_failed_child_is_not_mistaken_for_an_existing_service
    Dir.mktmpdir do |directory|
      assert_raises(RuntimeError) do
        Testservice.start(command: [RbConfig.ruby, '-e', 'exit 1', '--'],
                          config: config_path, directory: directory, timeout: 2)
      end
      refute File.exist?(File.join(directory, 'testservice.pid'))
      refute File.exist?(File.join(directory, 'testservice.url'))
    end
  end

  def test_unresponsive_service_is_reaped_after_readiness_timeout
    Dir.mktmpdir do |directory|
      child = "Signal.trap('TERM', 'IGNORE'); File.write('child.pid', Process.pid.to_s); sleep 30"
      error = assert_raises(RuntimeError) do
        Testservice.start(command: [RbConfig.ruby, '-e', child, '--'],
                          config: config_path, directory: directory, timeout: 1)
      end
      assert_equal 'Testservice readiness timed out', error.message
      pid = Integer(File.read(File.join(directory, 'child.pid')))
      assert_raises(Errno::ESRCH) { Process.kill(0, pid) }
      refute File.exist?(File.join(directory, 'testservice.pid'))
    end
  end

  def config_path
    File.expand_path('../../testservice/testservice-config.yml', __dir__)
  end
end
