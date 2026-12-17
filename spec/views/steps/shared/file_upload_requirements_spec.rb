require 'rails_helper'

RSpec.describe 'Shared file upload requirements', type: :view do
  before { stub_const('DocumentUpload::MAX_FILE_SIZE', 5) }

  { en: 'up to 5 megabytes', cy: 'hyd at 5 megabeit' }.each do |locale, guidance|
    it "displays the upload limit in #{locale} guidance" do
      I18n.with_locale(locale) { render partial: 'steps/shared/file_upload_requirements' }

      expect(rendered).to include(guidance)
    end

    it "lists the same supported formats in #{locale} guidance and errors" do
      I18n.with_locale(locale) do
        render partial: 'steps/shared/file_upload_requirements'
        server = I18n.t!('document_upload.errors.content_type', file_name: 'example.zip')
        dropzone = I18n.t!('shared.file_upload.file_wrong_format')

        expect(server).to include('example.zip')
        expect(dropzone).not_to include('%{file_name}')
        [rendered, server, dropzone].each do |message|
          expect(message.scan(/\b(?:Word|Excel|[A-Z]{3,4})\b/)).to match_array(
            %w[Word Excel PDF JPG GIF PNG TXT RTF ODT CSV TIFF BMP]
          )
        end
      end
    end

    it "describes the inclusive limit in #{locale} upload errors" do
      limit = locale == :en ? 'megabytes (MB) or less' : 'megabeit (MB) neu lai'
      server = I18n.t!('document_upload.errors.file_size', locale:, file_name: 'example.pdf', max_size: 5)
      dropzone = I18n.t!('shared.file_upload.file_too_big', locale:)

      expect(server).to include("5 #{limit}")
      expect(dropzone).to include("XXX #{limit}")
    end
  end
end
