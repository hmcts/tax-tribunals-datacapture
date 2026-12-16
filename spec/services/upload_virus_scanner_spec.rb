require 'rails_helper'
require 'tmpdir'

RSpec.describe 'UploadVirusScanner' do
  # Never invoke a real scanner or require signature downloads in the test suite.
  let(:scanner) { UploadVirusScanner }
  let(:bytes) { "\x00\xFF\r\nsynthetic".b }
  let(:executable) { File.join(@directory, 'scanner stub') }
  let(:record) { File.join(@directory, 'invocation') }

  around do |example|
    Dir.mktmpdir do |directory|
      @directory = directory
      example.run
    end
  end

  before { stub_const("#{scanner.name}::EXECUTABLE", executable) }

  def simulate(command)
    File.write(executable, <<~RUBY)
      #!#{RbConfig.ruby}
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
      simulate("exit #{status}")
      expect(scanner.scan(bytes)).to eq(outcome)
      expect_cleanup
    end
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
