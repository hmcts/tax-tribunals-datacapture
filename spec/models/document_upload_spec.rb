require 'spec_helper'

include ActionDispatch::TestProcess

RSpec.describe DocumentUpload do
  let(:file_path) { 'image.jpg' }
  let(:content_type) { 'image/jpeg' }
  let(:file) { fixture_file_upload(file_path, content_type) }
  let(:document_key) { 'doc_key' }

  subject { described_class.new(file, collection_ref: '123', document_key:) }

  before do
    allow(Uploader).to receive(:list_files).and_return([])
  end

  context 'for a tempfile' do
    let(:file) { Tempfile.new }

    subject { described_class.new(file, document_key:, content_type: 'image/jpeg', filename: 'image.jpg') }

    context '#file_name' do
      it 'should have a file name' do
        expect(subject.file_name).to eq('image.jpg')
      end
    end

    context '#file_size' do
      it 'should have a file size' do
        expect(subject.file_size).to eq(0)
      end
    end

    context '#content_type' do
      it 'should have a content_type' do
        expect(subject.content_type).to eq('image/jpeg')
      end
    end
  end

  context 'for an uploaded file' do
    context '#file_name' do
      it 'should have a file name' do
        expect(subject.file_name).to eq('image.jpg')
      end
    end

    context '#file_size' do
      it 'should have a file size' do
        expect(subject.file_size).to eq(2304)
      end
    end

    context '#content_type' do
      it 'should have a content_type' do
        expect(subject.content_type).to eq('image/jpeg')
      end
    end
  end

  context '#encoded_file_name' do
    it 'should have a base64 encoded file_name' do
      expect(subject.encoded_file_name).to eq("aW1hZ2UuanBn\n")
    end
  end

  context '#errors' do
    it 'should be empty upon initialization' do
      expect(subject.errors).to be_empty
    end
  end

  context '#collection_ref' do
    it 'should have a collection_ref if provided' do
      instance = described_class.new(file, document_key:, collection_ref: '12345')
      expect(instance.collection_ref).to eq('12345')
    end
  end

  context '#to_hash' do
    it 'should expose an attributes hash' do
      expect(subject.to_hash).to eq({name: 'image.jpg', encoded_name: "aW1hZ2UuanBn\n", collection_ref: '123'})
    end
  end

  describe 'ALLOWED_CONTENT_TYPES' do
    it 'maps the supported MIME types and aliases to their extensions' do
      expect(described_class::ALLOWED_CONTENT_TYPES).to eq(
        'application/pdf' => %w[.pdf],
        'application/msword' => %w[.doc],
        'application/vnd.ms-excel' => %w[.xls],
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document' => %w[.docx],
        'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' => %w[.xlsx],
        'application/vnd.oasis.opendocument.text' => %w[.odt],
        'application/rtf' => %w[.rtf],
        'text/plain' => %w[.txt],
        'text/rtf' => %w[.rtf],
        'text/csv' => %w[.csv],
        'image/gif' => %w[.gif],
        'image/jpeg' => %w[.jpg .jpeg],
        'image/pjpeg' => %w[.jpg .jpeg],
        'image/png' => %w[.png],
        'image/tiff' => %w[.tif .tiff],
        'image/bmp' => %w[.bmp],
        'image/x-bitmap' => %w[.bmp]
      )
    end
  end

  context '#valid?' do
    described_class::ALLOWED_CONTENT_TYPES.each do |mime_type, extensions|
      context "when the supplied MIME type is #{mime_type}" do
        let(:content_type) { mime_type }

        extensions.each do |extension|
          context "with a #{extension} file" do
            let(:file_path) { "uploads/sample#{extension}" }

            it { is_expected.to be_valid }
          end
        end
      end
    end

    it 'rejects a dropped package before looking up filenames in storage' do
      upload = described_class.new(file, filename: 'Homebrew.pkg', content_type: 'application/octet-stream',
                                         collection_ref: '123', document_key:)

      expect(upload).not_to be_valid
      expect(upload.errors).to have_key(:content_type)
      expect(Uploader).not_to have_received(:list_files)
    end

    it 'rejects JPEG bytes even when the supplied type and filename both claim PDF' do
      upload = described_class.new(file, filename: 'letter.pdf', content_type: 'application/pdf')

      expect(upload).not_to be_valid
      expect(upload.errors).to have_key(:content_type)
      expect(Uploader).not_to have_received(:list_files)
    end

    [
      ['unknown.bin', 'photo.jpg', 'image/jpeg'],
      ['unknown.bin', 'report.csv', 'text/csv'],
      ['sample.html', 'report.txt', 'text/plain'],
      ['ordinary.zip', 'letter.docx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'],
      ['sample.xlsx', 'letter.docx', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document'],
      ['sample.docx', 'report.xlsx', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'],
      ['sample.xls', 'letter.doc', 'application/msword'],
      ['sample.doc', 'report.xls', 'application/vnd.ms-excel']
    ].each do |sample, filename, mime_type|
      it "rejects #{sample} presented as #{filename}" do
        upload = described_class.new(fixture_file_upload("uploads/#{sample}", mime_type), filename:)

        expect(upload).not_to be_valid
        expect(upload.errors).to have_key(:content_type)
      end
    end

    it 'accepts a JPEG alias and leaves the complete file available for upload' do
      bytes = file.tempfile.read
      upload = described_class.new(file, content_type: 'image/pjpeg')

      expect(upload).to be_valid
      expect(file.tempfile.read).to eq(bytes)
    end

    it 'rejects known non-text content presented as plain text' do
      upload = described_class.new(file, filename: 'report.txt', content_type: 'text/plain')

      expect(upload).not_to be_valid
    end

    it 'matches the final extension case-insensitively' do
      allow(file).to receive(:original_filename).and_return('my.image.JpG')

      expect(subject).to be_valid
    end

    %w[image.pdf image.jpg.zip image image. .jpg].each do |filename|
      it "rejects #{filename} for a supplied JPEG MIME type" do
        allow(file).to receive(:original_filename).and_return(filename)

        expect(subject).not_to be_valid
        expect(subject.errors).to have_key(:content_type)
      end
    end

    it 'rejects an empty file with an allowed MIME type' do
      upload = described_class.new(fixture_file_upload('uploads/empty.txt', 'text/plain'))

      expect(upload).not_to be_valid
      expect(upload.errors).to have_key(:empty_file)
      expect(Uploader).not_to have_received(:list_files)
    end

    it 'accepts a file exactly at the size limit' do
      allow(file.tempfile).to receive(:size).and_return(described_class::MAX_FILE_SIZE.megabytes)

      expect(subject).to be_valid
    end

    it 'rejects a file one byte over the size limit' do
      allow(file.tempfile).to receive(:size).and_return(described_class::MAX_FILE_SIZE.megabytes + 1)
      expect(Marcel::MimeType).not_to receive(:for)

      expect(subject).not_to be_valid
      expect(subject.errors).to have_key(:file_size)
      expect(Uploader).not_to have_received(:list_files)
    end

    context 'when file is not valid due to content type' do
      let(:content_type) { 'application/zip' }

      it 'should not be valid' do
        expect(subject).to receive(:add_error).with(:content_type).and_call_original
        expect(subject.valid?).to eq(false)
        expect(subject.errors).not_to be_empty
      end
    end

    context 'file is checked for ascii-characters' do
      before do
        allow(subject).to receive(:original_filename).and_return('invalid £ name.jpg')
      end

      it 'should change the name' do
        subject.valid?
        expect(subject.file_name).to eq('invalid * name.jpg')
      end
    end

    context 'file is valid with welsh characters' do
      before do
        allow(subject).to receive(:original_filename).and_return('invalid âêîôûÚÙŵŷ name.jpg')
      end

      it 'should be valid' do
        expect(subject.valid?).to eq(true)
      end
    end
  end

  context '#file_name' do
    before do
      allow(subject).to receive(:original_filename).and_return(new_filename)
      allow(subject).to receive(:collection_ref).and_return('123')
      allow(Uploader).to receive(:list_files).and_return(uploaded_files)
    end

    context 'existing `image.jpg`, uploading `image.jpg`' do
      let(:new_filename) { 'image.jpg' }
      let(:uploaded_files) { [double(name: '123/foo/image.jpg',
                                     properties: { last_modified: 'Wed, 13 Apr 2022 11:03:21 +0000'})] }
      it { expect(subject.file_name).to eq('image(1).jpg') }
    end

    context 'existing `image(1).jpg`, uploading `image(1).jpg`' do
      let(:new_filename) { 'image(1).jpg' }
      let(:uploaded_files) { [double(name: 'foo/123/image(1).jpg',
                                     properties: { last_modified: 'Wed, 13 Apr 2022 11:03:21 +0000'})] }
      it { expect(subject.file_name).to eq('image(1)(1).jpg') }
    end

    context 'existing `image.jpg` and `image(1).jpg`, uploading `image.jpg`' do
      let(:new_filename) { 'image.jpg' }
      let(:uploaded_files) { [
        double(name: 'foo/123/image.jpg',
               properties: { last_modified: 'Wed, 13 Apr 2022 11:03:21 +0000'}),
        double(name: 'foo/123/image(1).jpg',
               properties: { last_modified: 'Wed, 13 Apr 2022 11:03:21 +0000'})
      ] }
      it { expect(subject.file_name).to eq('image(2).jpg') }
    end

    context 'existing `image.jpg`, `image(1).jpg` and `image(2).jpg`, uploading `image.jpg`' do
      let(:new_filename) { 'image.jpg' }
      let(:uploaded_files) {
        [
          double(name: 'foo/123/image.jpg',
                 properties: { last_modified: 'Wed, 13 Apr 2022 11:03:21 +0000'}),
          double(name: 'foo/123/image(1).jpg',
                 properties: { last_modified: 'Wed, 13 Apr 2022 11:03:21 +0000'}),
          double(name: 'foo/123/image(2).jpg',
                 properties: { last_modified: 'Wed, 13 Apr 2022 11:03:21 +0000'})
        ]
      }
      it { expect(subject.file_name).to eq('image(3).jpg') }
    end

    # Although we are filtering out by extension and do not allow files without extension, the following tests cover a
    # theoretical situation uploading files without an extension.
    describe 'files without an extension' do
      context 'existing `image`, uploading `image`' do
        let(:new_filename) { 'image' }
        let(:uploaded_files) { [double(name: 'foo/123/image',
                                       properties: { last_modified: 'Wed, 13 Apr 2022 11:03:21 +0000'})] }
        it { expect(subject.file_name).to eq('image(1)') }
      end

      context 'existing `image.`, uploading `image.`' do
        let(:new_filename) { 'image.' }
        let(:uploaded_files) { [double(name: 'foo/123/image.',
                                       properties: { last_modified: 'Wed, 13 Apr 2022 11:03:21 +0000'})] }
        it { expect(subject.file_name).to eq('image.(1).') }
      end

      context 'existing `.image`, uploading `.image`' do
        let(:new_filename) { '.image' }
        let(:uploaded_files) { [double(name: 'foo/123/.image',
                                       properties: { last_modified: 'Wed, 13 Apr 2022 11:03:21 +0000'})] }
        it { expect(subject.file_name).to eq('.image(1)') }
      end
    end
  end

  context '#upload!' do
    before do
      expect(file.tempfile).to receive(:read).and_call_original
    end

    context 'no error' do
      let(:response) { double('Response', error?: false) }

      context 'when the document_key was provided in the initializer' do
        subject { described_class.new(file, document_key: 'foo') }

        it 'should upload the document with that key' do
          expect(Uploader).to receive(:add_file)
            .with(hash_including(document_key: 'foo'))
            .and_return(double(name: '123/foo/bar.png'))

          subject.upload!(collection_ref: '123')
          expect(subject.errors?).to eq(false)
        end
      end

      context 'when the filename was sanitized' do
        subject { described_class.new(file, document_key: 'foo') }

        it 'should upload the document with that key' do
          expect(Uploader).to receive(:add_file).with(hash_including(document_key: 'foo'))
            .and_return(double('Uploader', name: 'new_file_name.jpg'))

          subject.upload!(collection_ref: '123')
          expect(subject.file_name).to eq 'new_file_name.jpg'
        end
      end

      context 'when the document_key was provided in the upload! params' do
        subject { described_class.new(file) }

        it 'should use file name from response' do
          expect(Uploader).to receive(:add_file).with(hash_including(document_key: 'bar'))
            .and_return(double('uploader', name: ''))

          subject.upload!(collection_ref: '123', document_key: 'bar')
          expect(subject.errors?).to eq(false)
        end
      end
    end

    context 'with error' do
      context 'response error' do
        let(:error) { double("Upstream error", code: 418, body: "Is it coffee you're looking for?") }
        it 'should upload the document' do
          expect(Uploader).to receive(:add_file).and_raise(Uploader::UploaderError, error)
          expect(subject).to receive(:add_error).with(:response_error).and_call_original
          subject.upload!(collection_ref: '123')
          expect(subject.errors?).to eq(true)
        end
      end
    end
  end
end
