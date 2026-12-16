require 'rails_helper'

RSpec.describe Uploader, '.add_file' do
  let(:storage) { instance_double(Azure::Storage::Blob::BlobService) }
  let(:pdf) { Rails.root.join('spec/fixtures/files/uploads/sample.pdf').binread }
  let(:scanner) { class_double('UploadVirusScanner').as_stubbed_const } # rubocop:disable RSpec/VerifiedDoubleReference

  before do
    allow(scanner).to receive(:scan)
    allow(described_class).to receive(:list_files).and_return([])
    allow(Azure::Storage::Blob::BlobService).to receive(:create).and_return(storage)
    allow(storage).to receive(:create_block_blob).and_return(double(name: 'ref/files/sample.pdf'))
  end

  def expect_internal_upload
    expect(storage).to have_received(:create_block_blob).with(anything, anything, pdf, anything).once
    expect(scanner).not_to have_received(:scan)
  end

  it 'uploads an internally generated case PDF' do
    tribunal_case = instance_double(TribunalCase, files_collection_ref: 'ref')
    document = TaxTribs::CaseDetailsPdf.new(tribunal_case, nil, double(pdf_filename: 'sample'))
    allow(document).to receive_messages(generate: pdf, pdf:)
    document.generate_and_upload
    expect_internal_upload
  end

  it 'restores a previously stored document in Sidekiq' do
    name = 'ref/files/sample.pdf'
    allow(storage).to receive(:get_blob).with('uploadedfiles', name).and_return([{}, Base64.strict_encode64(pdf)])
    Admin::RestoreImagesJob.new.perform(name)
    expect_internal_upload
  end

  it 'retries a stored NOA from the scheduled task' do
    backup = BackupNoa.new(collection_ref: 'ref', folder: 'files', filename: 'sample.pdf', data: pdf)
    BackupNoa.re_upload(backup)
    expect_internal_upload
    expect(backup).to be_destroyed
  end
end
