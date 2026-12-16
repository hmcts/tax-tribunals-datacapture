class UploadContentType
  TEXT_TYPES = ['text/plain', 'text/csv', 'application/octet-stream'].freeze
  TEXT_EXTENSIONS = ['.txt', '.csv'].freeze
  OFFICE_TYPES = ['application/x-ole-storage', 'application/msword', 'application/vnd.ms-excel'].freeze

  def self.compatible?(file, extension)
    file.rewind
    detected = Marcel::MimeType.for(file)
    return TEXT_TYPES.include?(detected) && UploadText.valid?(file) if TEXT_EXTENSIONS.include?(extension)
    if ['.doc', '.xls'].include?(extension)
      return OFFICE_TYPES.include?(detected) && UploadOle.compatible?(file, extension)
    end

    DocumentUpload::ALLOWED_CONTENT_TYPES.fetch(detected, []).include?(extension)
  ensure
    file.rewind
  end
end
