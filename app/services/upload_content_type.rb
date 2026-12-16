class UploadContentType
  # Marcel cannot distinguish these formats by signature alone.
  AMBIGUOUS_TYPES = {
    'application/x-ole-storage' => ['.doc', '.xls'],
    'application/octet-stream' => ['.txt', '.csv']
  }.freeze

  def self.compatible?(file, extension)
    file.rewind
    detected = Marcel::MimeType.for(file)
    extensions = DocumentUpload::ALLOWED_CONTENT_TYPES.fetch(detected) { AMBIGUOUS_TYPES.fetch(detected, []) }
    extensions.include?(extension)
  ensure
    file.rewind
  end
end
