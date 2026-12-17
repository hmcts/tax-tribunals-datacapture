class UploadText
  CHUNK_SIZE = 16 * 1024
  # Allow tabs and line endings without imposing a CSV dialect.
  BINARY_CONTROLS = /[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/

  def self.valid?(file)
    file.rewind
    first = file.read(CHUNK_SIZE)
    return false unless first
    first = first.b
    encoding = first.start_with?("\xFF\xFE".b, "\xFE\xFF".b) ? 'UTF-16' : 'UTF-8'
    valid_chunks?(file, first, encoding)
  rescue Encoding::InvalidByteSequenceError, Encoding::UndefinedConversionError
    return false unless encoding == 'UTF-8' && !first.start_with?("\xEF\xBB\xBF".b)

    # Retry the entire unmarked file, never just the chunk that failed.
    file.rewind
    windows_text?(file)
  end

  def self.valid_chunks?(file, chunk, encoding)
    # The converter retains partial characters between reads and checks the final one at EOF.
    utf8 = encoding == 'UTF-8'
    converter = Encoding::Converter.new(encoding, utf8 ? 'UTF-16LE' : 'UTF-8')
    while chunk
      decoded = converter.convert(chunk)
      return false if (utf8 ? chunk.b : decoded).match?(BINARY_CONTROLS)

      chunk = file.read(CHUNK_SIZE)
    end
    converter.finish
    true
  end
  private_class_method :valid_chunks?

  def self.windows_text?(file)
    valid_chunks?(file, file.read(CHUNK_SIZE), 'Windows-1252')
  rescue Encoding::InvalidByteSequenceError, Encoding::UndefinedConversionError
    false
  end
  private_class_method :windows_text?
end
