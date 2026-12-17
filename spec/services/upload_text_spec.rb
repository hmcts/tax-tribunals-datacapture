require 'spec_helper'

RSpec.describe UploadText do
  before { stub_const('UploadText::CHUNK_SIZE', 8) }

  it 'uses bounded reads and handles a UTF-8 character split across reads' do
    file = StringIO.new("1234567ŵ".b)
    expect(file).to receive(:read).with(8).at_least(:twice).and_call_original

    expect(described_class.valid?(file)).to be(true)
  end

  it 'handles a UTF-16 surrogate pair split across reads' do
    file = StringIO.new("\uFEFFab😀".encode('UTF-16LE').b)

    expect(described_class.valid?(file)).to be(true)
  end

  it 'allows a Windows-1252 character in a later chunk' do
    expect(described_class.valid?(StringIO.new("12345678\xA3".b))).to be(true)
  end

  it 'does not switch encodings halfway through a file' do
    # The UTF-8 bytes for Ł include 0x81, undefined in Windows-1252.
    file = StringIO.new("123456Ł".b + "\xA3".b)

    expect(described_class.valid?(file)).to be(false)
  end

  it 'rejects an incomplete final character after a UTF-8 BOM' do
    expect(described_class.valid?(StringIO.new("\xEF\xBB\xBF12345\xC3".b))).to be(false)
  end
end
