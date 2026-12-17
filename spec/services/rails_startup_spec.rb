require 'rails_helper'
require 'tmpdir'
require 'timeout'

RSpec.describe UploadVirusScanner, '.scan during Rails container startup' do
  around do |example|
    Dir.mktmpdir do |directory|
      @directory = directory
      example.run
    ensure
      if @pid
        Process.kill('KILL', -@pid)
        Process.wait(@pid)
      end
    end
  end

  def start(mirror = 'sandbox')
    ['bundle', 'freshclam', 'clamd', 'clamdscan'].each do |command|
      path = File.join(@directory, command)
      File.write(path, <<~SH)
        #!/bin/sh
        command=${0##*/}
        echo "$command $*" >> events
        case "$command" in
          freshclam)
            cat "${1#--config-file=}" > settings
            if test -f offline; then exit 2; fi
            case "$*" in *--daemon*) ;; *) exit 0 ;; esac ;;
          clamdscan)
            if [ "$1" = --version ]; then
              test -f ready || exit 2
              date -u '+ClamAV 1.4.7/123/%a %b %e %T %Y'
            else
              echo "$3: OK"
            fi
            exit 0 ;;
        esac
        echo $$ > "$command.pid"
        exec sleep 30
      SH
      File.chmod(0o700, path)
    end
    # Substitute only the fixed scanner executable in the isolated process.
    File.write(File.join(@directory, 'client.rb'), <<~RUBY)
      require #{Rails.root.join('app/services/upload_virus_scanner.rb').to_s.inspect}
      UploadVirusScanner.send(:remove_const, :EXECUTABLE)
      UploadVirusScanner::EXECUTABLE = File.expand_path('clamdscan')
    RUBY
    env = { 'CLAMAV_MIRROR' => mirror, 'PUMA_PORT' => '8000', 'PATH' => "#{@directory}:#{ENV.fetch('PATH')}" }
    @pid = Process.spawn(env, RbConfig.ruby, '-r./client', Rails.root.join('bin/supervise_server').to_s,
                         chdir: @directory, pgroup: true, out: File.join(@directory, 'log'), err: [:child, :out])
  end

  def events
    File.read(File.join(@directory, 'events'))
  rescue Errno::ENOENT
    ''
  end

  def finish
    status = Timeout.timeout(5) { Process.wait2(@pid).last }
    @pid = nil
    status
  end

  it 'withholds Puma until the scanner is usable and stops the group on daemon failure' do
    start
    Timeout.timeout(8) { sleep 0.05 until events.include?('clamdscan --version') }
    expect(events).not_to include('bundle')
    FileUtils.touch(File.join(@directory, 'ready'))
    pid_files = ['bundle', 'freshclam', 'clamd'].map { |name| File.join(@directory, "#{name}.pid") }
    Timeout.timeout(8) { sleep 0.05 until pid_files.all? { |path| File.size?(path) } }
    expect(events).to include('clamdscan --fdpass', '--daemon', '--no-dns', 'bundle exec puma -p 8000')
    expect(File.read(File.join(@directory, 'settings'))).to include(
      'PrivateMirror https://clamav-mirror.sandbox.platform.hmcts.net', 'TestDatabases yes', "Checks 1\n"
    )
    Process.kill('TERM', File.read(File.join(@directory, 'clamd.pid')).to_i)
    expect(finish).not_to be_success
    expect { Process.kill(0, File.read(File.join(@directory, 'bundle.pid')).to_i) }.to raise_error(Errno::ESRCH)
  end

  it 'keeps Puma offline if the initial platform mirror update fails and accepts shutdown' do
    FileUtils.touch(File.join(@directory, 'offline'))
    start('platform')
    Timeout.timeout(5) { sleep 0.05 until File.read(File.join(@directory, 'log')).include?('retrying') }
    settings = File.read(File.join(@directory, 'settings'))
    expect(settings).to include('PrivateMirror https://clamav-mirror.platform.hmcts.net')
    expect(events).not_to match(/bundle|clamd/)
    Process.kill('TERM', @pid)
    expect(finish).to be_success
  end

  it 'rejects unapproved mirrors before starting any child' do
    start('public')
    expect(finish).not_to be_success
    expect(events).to be_empty
  end
end
