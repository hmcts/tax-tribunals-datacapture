require 'spec_helper'

# Keep the MS-CFB fixture layout independent of the parser's offsets.
class OleFixture
  SIGNATURE = ['d0cf11e0a1b11ae1'].pack('H*').freeze
  VERSION_OFFSET = 24
  MINOR_VERSION = 0x003e
  SECTOR_SHIFTS = { 3 => 9, 4 => 12 }.freeze
  LITTLE_ENDIAN = 0xfffe
  MINI_SECTOR_SHIFT = 6
  MINI_STREAM_CUTOFF = 4096
  SECTOR_COUNTS_OFFSET = 40
  HEADER_SIZE = 512

  FAT_SECTOR = 0
  DIRECTORY_SECTOR = 1
  EXTRA_SECTOR = 2
  FAT_MARKER = 0xfffffffd
  END_OF_CHAIN = 0xfffffffe
  FREE_BYTE = "\xff".b.freeze

  ENTRY_SIZE = 128
  NAME_SIZE = 64
  STREAM_START_OFFSET = 116
  STORAGE = 1
  STREAM = 2
  ROOT = 5
  BLACK = 1
  NO_STREAM = 0xffffffff
  FIRST_CHILD = 1
  SECOND_CHILD = 2

  attr_accessor :directory_sector, :next_sector, :extra_sector, :entries

  def initialize(name, version:)
    @version = version
    @shift = SECTOR_SHIFTS.fetch(version)
    @size = 1 << @shift
    @directory_sector = DIRECTORY_SECTOR
    @next_sector = END_OF_CHAIN
    @extra_sector = ''.b
    @entries = [entry(name)]
  end

  def bytes
    header + fat + directory.ljust(@size, "\0") + extra_sector.ljust(@size, "\0")
  end

  def entries_per_sector
    @size / ENTRY_SIZE
  end

  def entry(label, type = STREAM, child: NO_STREAM, right: NO_STREAM, name_length: nil)
    encoded = "#{label}\0".encode('UTF-16LE').b
    record = encoded.ljust(NAME_SIZE, "\0")
    record << [name_length || encoded.bytesize].pack('v') << [type, BLACK].pack('CC')
    record << [NO_STREAM, right, child].pack('V*')
    record = record.ljust(STREAM_START_OFFSET, "\0")
    record << [EXTRA_SECTOR, MINI_STREAM_CUTOFF].pack('VQ<') if type == STREAM
    record.ljust(ENTRY_SIZE, "\0")
  end

  def directory
    entry('Root Entry', ROOT, child: FIRST_CHILD) + entries.join
  end

  def fat
    [FAT_MARKER, next_sector, END_OF_CHAIN].pack('V*').ljust(@size, FREE_BYTE)
  end

  def header
    version_fields = [MINOR_VERSION, @version, LITTLE_ENDIAN, @shift, MINI_SECTOR_SHIFT]
    bytes = SIGNATURE.ljust(VERSION_OFFSET, "\0") << version_fields.pack('v*')
    # Version 3 reserves the directory count field. Both versions use one FAT sector.
    directory_count = @version == 3 ? 0 : 1
    bytes = bytes.ljust(SECTOR_COUNTS_OFFSET, "\0")
    bytes << [directory_count, 1, directory_sector, 0, MINI_STREAM_CUTOFF].pack('V*')
    # No mini-FAT or extended DIFAT chains.
    bytes << [END_OF_CHAIN, 0, END_OF_CHAIN, 0, FAT_SECTOR].pack('V*')
    bytes.ljust(HEADER_SIZE, FREE_BYTE).ljust(@size, "\0")
  end
end

RSpec.describe UploadContentType, '.compatible?' do
  let(:version) { 3 }
  let(:name) { 'WordDocument' }
  let(:fixture) { OleFixture.new(name, version:) }
  let(:bytes) { fixture.bytes }

  def accepts?(extension)
    described_class.compatible?(StringIO.new(bytes), extension)
  end

  it 'distinguishes Word from Excel' do
    expect(accepts?('.doc')).to be(true)
    expect(accepts?('.xls')).to be(false)
  end

  ['Book', 'Workbook'].each do |stream|
    context "with a #{stream} stream" do
      let(:name) { stream }
      let(:version) { 4 }

      it 'recognises Excel in a version 4 container' do
        expect(accepts?('.xls')).to be(true)
        expect(accepts?('.doc')).to be(false)
      end
    end
  end

  it 'ignores nested streams and unrelated bytes' do
    storage = fixture.entry('Object', OleFixture::STORAGE, child: OleFixture::SECOND_CHILD)
    fixture.entries = [storage, fixture.entry(name)]
    expect(accepts?('.doc')).to be(false)
  end

  it 'rejects conflicting top-level formats' do
    fixture.entries = [fixture.entry(name, right: OleFixture::SECOND_CHILD), fixture.entry('Book')]
    expect(accepts?('.doc')).to be(false)
    expect(accepts?('.xls')).to be(false)
  end

  it 'follows the directory chain to a sibling in another sector' do
    fixture.entries = [fixture.entry('Other', right: fixture.entries_per_sector)]
    fixture.next_sector = OleFixture::EXTRA_SECTOR
    fixture.extra_sector = fixture.entry(name)
    expect(accepts?('.doc')).to be(true)
  end

  it 'rejects cyclic sector chains' do
    fixture.next_sector = OleFixture::DIRECTORY_SECTOR
    expect(accepts?('.doc')).to be(false)
  end

  it 'rejects a malformed stream name length' do
    fixture.entries = [fixture.entry(name, name_length: OleFixture::NAME_SIZE + 1)]
    expect(accepts?('.doc')).to be(false)
  end

  it 'rejects an unrelated root stream' do
    fixture.entries = [fixture.entry('PowerPoint Document')]
    expect(accepts?('.doc')).to be(false)
    expect(accepts?('.xls')).to be(false)
  end

  it 'rejects a sibling outside the directory' do
    fixture.entries = [fixture.entry(name, right: fixture.entries_per_sector)]
    expect(accepts?('.doc')).to be(false)
  end

  it 'rejects cyclic siblings' do
    fixture.entries = [fixture.entry(name, right: OleFixture::FIRST_CHILD)]
    expect(accepts?('.doc')).to be(false)
  end

  it 'rejects a directory sector outside the file' do
    fixture.directory_sector = OleFixture::EXTRA_SECTOR + 1
    expect(accepts?('.doc')).to be(false)
  end

  it 'rejects a truncated directory' do
    bytes.replace(fixture.header + fixture.fat + fixture.directory.chop)
    expect(accepts?('.doc')).to be(false)
  end
end
