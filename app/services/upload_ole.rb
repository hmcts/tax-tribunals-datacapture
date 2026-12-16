# Read only the MS-CFB directory and allocation tables, not document contents.
# Microsoft specification: https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-cfb/
class UploadOle
  class Invalid < StandardError; end
  # MS-CFB §2.2: header fields (byte offsets from the start of the file).
  HEADER_SIZE = 512
  SIGNATURE = ['D0CF11E0A1B11AE1'].pack('H*').freeze
  VERSION_OFFSET = 26
  BYTE_ORDER_OFFSET = 28
  SECTOR_SHIFT_OFFSET = 30
  FAT_COUNT_OFFSET = 44
  FIRST_DIRECTORY_SECTOR_OFFSET = 48
  FIRST_DIFAT_SECTOR_OFFSET = 68
  HEADER_DIFAT_OFFSET = 76
  LITTLE_ENDIAN = 0xfffe
  SECTOR_SHIFTS = { 3 => 9, 4 => 12 }.freeze

  # MS-CFB §§2.3–2.4: FAT and DIFAT sector references.
  SECTOR_ID_SIZE = 4
  END_OF_CHAIN = 0xfffffffe

  # MS-CFB §2.6.1: directory fields (byte offsets within each entry).
  ENTRY_SIZE = 128
  NAME_LENGTH_OFFSET = 64
  TYPE_OFFSET = 66
  LEFT_SIBLING_OFFSET = 68
  RIGHT_SIBLING_OFFSET = 72
  CHILD_OFFSET = 76
  STREAM_TYPE = 2
  ROOT_STORAGE_TYPE = 5
  NO_STREAM = 0xffffffff
  NAME_TERMINATOR = "\0\0".b.freeze

  MAX_DIRECTORY_ENTRIES = 16_384
  FORMATS = { 'WordDocument' => '.doc', 'Workbook' => '.xls', 'Book' => '.xls' }.freeze

  # Accept only a single recognised root-level format matching the claimed extension.
  def self.compatible?(file, extension)
    FORMATS.value?(extension) && new(file).formats == [extension]
  rescue Invalid
    false
  end

  # Validate the header and locate the directory sectors for this file's sector size.
  def initialize(file)
    @file = file
    header = read_at(0, HEADER_SIZE)
    raise Invalid unless header.start_with?(SIGNATURE)

    version = uint16(header, VERSION_OFFSET)
    shift = uint16(header, SECTOR_SHIFT_OFFSET)
    raise Invalid unless uint16(header, BYTE_ORDER_OFFSET) == LITTLE_ENDIAN && SECTOR_SHIFTS[version] == shift

    @size = 1 << shift
    @count = (file.size / @size) - 1
    @fat = fat_sectors(header)
    @directory = directory_sectors(uint32(header, FIRST_DIRECTORY_SECTOR_OFFSET))
  end

  # Collect distinct Word and Excel formats from the root storage's sibling tree.
  def formats
    root = entry(0)
    raise Invalid unless root.getbyte(TYPE_OFFSET) == ROOT_STORAGE_TYPE

    # Follow siblings only: a storage's children may be embedded documents.
    pending = [uint32(root, CHILD_OFFSET)]
    seen = Set.new
    found = []
    until pending.empty?
      id = pending.pop
      next if id == NO_STREAM
      raise Invalid unless seen.add?(id)

      record = entry(id)
      pending << uint32(record, LEFT_SIBLING_OFFSET) << uint32(record, RIGHT_SIBLING_OFFSET)
      found << stream_format(record) if record.getbyte(TYPE_OFFSET) == STREAM_TYPE
    end
    found.compact.uniq
  end

  private

  # Read an unsigned 16-bit little-endian integer at the given byte offset.
  def uint16(bytes, offset)
    bytes.unpack1('v', offset:)
  end

  # Read an unsigned 32-bit little-endian integer at the given byte offset.
  def uint32(bytes, offset = 0)
    bytes.unpack1('V', offset:)
  end

  # Decode consecutive 32-bit sector IDs from the offset to the end of the buffer.
  def sector_ids(bytes, offset = 0)
    bytes.unpack('V*', offset:)
  end

  # Decode the null-terminated UTF-16LE stream name and look up its extension.
  def stream_format(record)
    length = uint16(record, NAME_LENGTH_OFFSET)
    raise Invalid unless length.even? && length.between?(NAME_TERMINATOR.bytesize, NAME_LENGTH_OFFSET)

    name = record.byteslice(0, length)
    raise Invalid unless name.end_with?(NAME_TERMINATOR)

    FORMATS[name.delete_suffix(NAME_TERMINATOR).encode('UTF-8', 'UTF-16LE')]
  rescue Encoding::InvalidByteSequenceError
    raise Invalid
  end

  # The header ends with FAT sector IDs; larger files continue in DIFAT sectors.
  def fat_sectors(header)
    count = uint32(header, FAT_COUNT_OFFSET)
    raise Invalid unless count.between?(1, @count)

    ids = sector_ids(header, HEADER_DIFAT_OFFSET)
    next_id = uint32(header, FIRST_DIFAT_SECTOR_OFFSET)
    seen = Set.new
    while ids.length < count
      raise Invalid unless seen.add?(next_id)

      more = sector_ids(read_at(offset(next_id), @size))
      next_id = more.pop
      ids.concat(more)
    end
    ids.take(count)
  end

  # Follow the directory's FAT chain in order, rejecting cycles and oversized directories.
  def directory_sectors(id)
    seen = Set.new
    until id == END_OF_CHAIN
      raise Invalid unless seen.add?(id) && seen.size * @size <= MAX_DIRECTORY_ENTRIES * ENTRY_SIZE

      offset(id)
      index, position = (id * SECTOR_ID_SIZE).divmod(@size)
      fat_id = @fat.fetch(index) { raise Invalid }
      id = uint32(read_at(offset(fat_id) + position, SECTOR_ID_SIZE))
    end
    seen.to_a
  end

  # Locate a directory entry by its index across the directory sector chain.
  def entry(id)
    index, position = (id * ENTRY_SIZE).divmod(@size)
    sector = @directory.fetch(index) { raise Invalid }
    read_at(offset(sector) + position, ENTRY_SIZE)
  end

  # Convert a sector ID to a file offset. Sector zero follows the padded header.
  def offset(id)
    raise Invalid unless id < @count

    (id + 1) * @size
  end

  # Require a complete read so truncated records never reach the field decoders.
  def read_at(position, length)
    @file.seek(position)
    data = @file.read(length)
    raise Invalid unless data&.bytesize == length

    data
  end
end
