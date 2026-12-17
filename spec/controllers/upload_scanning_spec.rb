require 'rails_helper'

RSpec.describe DocumentsController do
  let(:scanner) { UploadVirusScanner }
  let(:storage) { instance_double(Azure::Storage::Blob::BlobService) }
  let(:tribunal_case) { instance_double(TribunalCase, files_collection_ref: 'ref', case_status: nil) }
  let(:file) { fixture_file_upload('uploads/sample.jpg', 'image/jpeg') }
  let(:bytes) { File.binread(file.path) }
  let(:locale) { :en }

  before do
    allow(controller).to receive(:current_tribunal_case).and_return(tribunal_case)
    session[:current_step_path] = '/upload'
    allow(Uploader).to receive(:list_files).and_return([])
    allow(Azure::Storage::Blob::BlobService).to receive(:create).and_return(storage)
    allow(storage).to receive(:create_block_blob).and_return(double(name: 'ref/files/sample.jpg'))
    allow(scanner).to receive(:scan).and_return(:clean)
    allow(BackupNoa).to receive(:keep_noa)
  end

  after { expect(BackupNoa).not_to have_received(:keep_noa) }

  def upload(format)
    local_post :create, params: { document: file, document_key: 'supporting_documents', locale: }, format:
  end

  def expect_clean_upload
    expect(scanner).to have_received(:scan).with(bytes).once.ordered
    expect(storage).to have_received(:create_block_blob).with(anything, anything, bytes, anything).once.ordered
  end

  it 'scans the exact bytes once before writing a Dropzone upload' do
    upload(:json)
    expect_clean_upload
    expect(response).to have_http_status(:created)
  end

  it 'scans the HTML fallback before writing and redirecting' do
    upload(:html)
    expect_clean_upload
    expect(response).to redirect_to('/upload')
    expect(flash.alert).to be_nil
  end

  it 'rejects invalid content before scanning or storage' do
    allow(file).to receive(:original_filename).and_return('sample.pdf')
    file.content_type = 'application/pdf'
    upload(:json)
    expect(response).to have_http_status(:unprocessable_entity)
    message = I18n.t!('document_upload.errors.content_type', locale:, file_name: 'sample.pdf')
    expect(response.parsed_body).to eq('error' => message)
    expect(scanner).not_to have_received(:scan)
    expect(Uploader).not_to have_received(:list_files)
    expect(Azure::Storage::Blob::BlobService).not_to have_received(:create)
  end

  languages = [:en, :cy].freeze
  { infected: :virus_detected, error: :response_error, nil => :response_error }.each do |result, error|
    context "when the scanner returns #{result.inspect}" do
      before { allow(scanner).to receive(:scan).and_return(result) }

      languages.each do |language|
        context "in #{language}" do
          let(:locale) { language }
          let(:message) { I18n.t!("document_upload.errors.#{error}", locale:, file_name: 'sample.jpg') }

          it 'rejects Dropzone uploads with a translated error' do
            upload(:json)
            expect(storage).not_to have_received(:create_block_blob)
            expect(response).to have_http_status(:unprocessable_entity)
            expect(response.parsed_body).to eq('error' => message)
          end

          it 'returns the HTML fallback to the upload step with an alert' do
            upload(:html)
            expect(storage).not_to have_received(:create_block_blob)
            expect(response).to redirect_to('/upload')
            expect(flash.alert[error]).to include(message)
          end
        end
      end
    end
  end

  describe 'single-file forms using DocumentAttachable' do
    let(:form) { Steps::Details::LetterUploadForm.new(tribunal_case:, supporting_letter_document: file) }

    before do
      allow(tribunal_case).to receive(:documents).with(:supporting_letter).and_return([])
      allow(tribunal_case).to receive(:having_problems_uploading=)
      allow(tribunal_case).to receive(:update).and_return(true)
    end

    it 'scans once before writing the letter' do
      expect(form.save).to be(true)
      expect_clean_upload
    end

    context 'with EICAR uploaded as plain text' do
      let(:bytes) do
        # Build the harmless test signature at runtime rather than checking in a fixture.
        'X5O!P%@AP[4\PZX54(P^)7CC)7}$' + 'EICAR-STANDARD-ANTIVIRUS-TEST-FILE!$H+H*'
      end
      let(:file) { Rack::Test::UploadedFile.new(StringIO.new(bytes), 'text/plain', original_filename: 'eicar.txt') }

      it 'passes the exact bytes to the scanner and rejects detection before writing' do
        allow(scanner).to receive(:scan).with(bytes).and_return(:infected)

        expect(form.save).to be(false)
        expect(scanner).to have_received(:scan).with(bytes).once
        expect(storage).not_to have_received(:create_block_blob)
        expect(tribunal_case).not_to have_received(:update)
        message = I18n.t!('document_upload.errors.virus_detected', file_name: 'eicar.txt')
        expect(form.errors[:supporting_letter_document]).to include(message)
      end
    end

    { infected: :virus_detected, error: :response_error }.each do |result, error|
      it "adds a field error without saving when the result is #{result}" do
        allow(scanner).to receive(:scan).and_return(result)
        expect(form.save).to be(false)
        expect(storage).not_to have_received(:create_block_blob)
        expect(tribunal_case).not_to have_received(:update)
        message = I18n.t!("document_upload.errors.#{error}", file_name: 'sample.jpg')
        expect(form.errors[:supporting_letter_document]).to include(message)
      end
    end
  end
end
