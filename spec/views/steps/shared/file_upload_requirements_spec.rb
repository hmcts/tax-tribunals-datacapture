require 'rails_helper'

RSpec.describe 'Shared file upload requirements', type: :view do
  before { stub_const('DocumentUpload::MAX_FILE_SIZE', 5) }

  { en: 'up to 5 megabytes', cy: 'hyd at 5 megabeit' }.each do |locale, guidance|
    it "displays the upload limit in #{locale} guidance" do
      I18n.with_locale(locale) { render partial: 'steps/shared/file_upload_requirements' }

      expect(rendered).to include(guidance)
    end
  end
end
