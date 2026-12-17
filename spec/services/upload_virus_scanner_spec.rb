require 'rails_helper'
require 'tmpdir'

RSpec.describe UploadVirusScanner do
  # Never invoke a real scanner or require signature downloads in the test suite.
  let(:scanner) { described_class }
  let(:bytes) { "\x00\xFF\r\nsynthetic".b }
  let(:executable) { File.join(@directory, 'scanner stub') }
  let(:record) { File.join(@directory, 'invocation') }
  let(:version) { "ClamAV 1.4.7/28212/#{Time.now.utc.asctime}" }

  around do |example|
    Dir.mktmpdir do |directory|
      @directory = directory
      example.run
    end
  end

  before { stub_const("#{scanner.name}::EXECUTABLE", executable) }

  describe 'scanner executable' do
    before { stub_const('RUBY_PLATFORM', 'arm64-darwin') }

    it 'uses the Homebrew client for native macOS development' do
      allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new('development'))
      expect(scanner.new.send(:scanner_executable)).to eq('/opt/homebrew/bin/clamdscan')
    end

    it 'retains the configured client outside development' do
      expect(scanner.new.send(:scanner_executable)).to eq(executable)
    end
  end

  describe '.check!' do
    before { allow(scanner).to receive(:scan).and_return(:error) }

    it 'does not allow the local setting to disable deployed scanning' do
      allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new('production'))
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with('SCAN_LOCAL_UPLOADS').and_return('false')
      expect { scanner.check!(bytes) }.to raise_error(Uploader::UploaderError)
    end

    context 'in development' do
      before do
        allow(Rails).to receive(:env).and_return(ActiveSupport::StringInquirer.new('development'))
        allow(ENV).to receive(:[]).and_call_original
      end

      it 'does not require a local scanner by default' do
        allow(ENV).to receive(:[]).with('SCAN_LOCAL_UPLOADS').and_return(nil)
        scanner.check!(bytes)
        expect(scanner).not_to have_received(:scan)
      end

      it 'fails closed when local scanning is requested but unavailable' do
        allow(ENV).to receive(:[]).with('SCAN_LOCAL_UPLOADS').and_return('true')
        expect { scanner.check!(bytes) }.to raise_error(Uploader::UploaderError)
      end
    end
  end

  def simulate(command)
    File.write(executable, <<~RUBY)
      #!#{RbConfig.ruby}
      if ARGV == ['--version']
        puts #{version.inspect}
        exit 0
      end
      input = ARGV.last
      File.binwrite(#{record.inspect}, [Process.pid, input, File.binread(input)].join("\\0"))
      #{command}
    RUBY
    File.chmod(0o700, executable)
  end

  def expect_cleanup
    pid, path, contents = File.binread(record).split("\0", 3)
    expect(contents).to eq(bytes)
    expect(Pathname.new(path)).to be_absolute
    expect(File).not_to exist(path)
    expect { Process.waitpid(Integer(pid), Process::WNOHANG) }.to raise_error(Errno::ECHILD)
  end

  { 0 => :clean, 1 => :infected, 2 => :error, 127 => :error }.each do |status, outcome|
    it "returns #{outcome} for exit status #{status} and removes the binary input" do
      verdict = status == 1 ? 'Test.Signature FOUND' : 'OK'
      simulate("puts input + ': #{verdict}'; exit #{status}")
      expect(scanner.scan(bytes)).to eq(outcome)
      expect_cleanup
    end
  end

  context 'with stale signatures' do
    let(:version) { "ClamAV 1.4.7/28212/#{4.days.ago.utc.asctime}" }

    it 'rejects the upload before scanning' do
      simulate("puts input + ': OK'")
      expect(scanner.scan(bytes)).to eq(:error)
      expect(File).not_to exist(record)
    end
  end

  context 'without an active database version' do
    let(:version) { 'ClamAV 1.4.7' }

    it 'does not accept a clean exit' do
      simulate("puts input + ': OK'")
      expect(scanner.scan(bytes)).to eq(:error)
    end
  end

  it 'does not accept a successful exit without an explicit verdict' do
    simulate('exit 0')
    expect(scanner.scan(bytes)).to eq(:error)
  end

  it 'does not label a scan limit as an infection' do
    simulate("puts input + ': Heuristics.Limits.Exceeded.MaxFileSize FOUND'; exit 1")
    expect(scanner.scan(bytes)).to eq(:error)
  end

  it 'fails closed when the scanner cannot be started' do
    expect(scanner.scan(bytes)).to eq(:error)
  end

  it 'treats signal termination as a scanner failure, not an infection' do
    simulate("Process.kill('KILL', Process.pid)")
    expect(scanner.scan(bytes)).to eq(:error)
    expect_cleanup
  end

  it 'terminates and reaps an unresponsive scanner even if it ignores TERM' do
    stub_const('UploadVirusScanner::TIMEOUT_SECONDS', 1)
    simulate("Signal.trap('TERM', 'IGNORE'); sleep 10; exit 0")
    expect(scanner.scan(bytes)).to eq(:error)
    expect_cleanup
  end
end
