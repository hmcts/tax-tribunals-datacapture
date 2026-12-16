class UploadContentType
  TEXT_TYPES = ['text/plain', 'text/csv', 'application/octet-stream'].freeze
  TEXT_EXTENSIONS = ['.txt', '.csv'].freeze

  def self.compatible?(file, extension)
    file.rewind
    detected = Marcel::MimeType.for(file)
    return TEXT_TYPES.include?(detected) && UploadText.valid?(file) if TEXT_EXTENSIONS.include?(extension)
    return ['.doc', '.xls'].include?(extension) if detected == 'application/x-ole-storage'

    DocumentUpload::ALLOWED_CONTENT_TYPES.fetch(detected, []).include?(extension)
  ensure
    file.rewind
  end
end
