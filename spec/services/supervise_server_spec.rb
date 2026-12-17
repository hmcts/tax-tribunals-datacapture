require 'rails_helper'

RSpec.describe 'Web container supervisor' do
  let(:entrypoint) { Rails.root.join('bin/supervise_server') }
  let(:updater) { ['freshclam', /\A--config-file=/, '--no-dns'] }

  before do
    allow(Signal).to receive(:trap).with('INT').and_return('DEFAULT')
    allow(Signal).to receive(:trap).with('TERM').and_return('DEFAULT')
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with('PUMA_PORT').and_return('8000')
    allow(UploadVirusScanner).to receive(:scan).with('Rails startup check').and_return(:clean)
    allow(Process).to receive(:spawn).with(*updater).and_return(10)
    allow(Process).to receive(:spawn).with({ 'TZ' => 'UTC', 'LC_ALL' => 'C' }, 'clamd').and_return(11)
    allow(Process).to receive(:spawn).with(*updater, '--daemon', '--foreground', '--daemon-notify=/etc/clamav/clamd.conf').and_return(12)
    allow(Process).to receive(:spawn).with('bundle', 'exec', 'puma', '-p', '8000').and_return(13)
    allow(Process).to receive(:wait2).with(10).and_return([10, instance_double(Process::Status, success?: true)])
    allow(Process).to receive(:waitall).and_return([])
  end

  def expect_shutdown(message)
    expect do
      expect { load entrypoint, true }.to raise_error(SystemExit) { |error| expect(error.status).to eq(1) }
    end.to output(message).to_stderr
  end

  it 'ignores an unrelated successful exit and shuts down only when Puma exits' do
    allow(Process).to receive(:wait2).with(no_args).and_return([99, 'exit 0'], [13, 'exit 0'])
    expect(Process).to receive(:kill).with('TERM', 11)
    expect(Process).to receive(:kill).with('TERM', 12)

    expect_shutdown("Puma exited unexpectedly: exit 0\n")
  end

  it 'warns without shutting down when FreshClam exits, but shuts down when clamd exits' do
    allow(Process).to receive(:wait2).with(no_args).and_return([12, 'exit 1'], [11, 'exit 1'])
    expect(Process).to receive(:kill).with('TERM', 13)

    expect_shutdown("FreshClam exited unexpectedly; signature updates stopped: exit 1\nclamd exited unexpectedly: exit 1\n")
  end
end
