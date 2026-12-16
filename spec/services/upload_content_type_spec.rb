require 'spec_helper'

RSpec.describe UploadContentType do
  describe '.compatible?' do
    it 'limits a generic OLE signature to legacy Word and Excel extensions' do
      file = StringIO.new('legacy document')
      allow(Marcel::MimeType).to receive(:for).with(file).and_return('application/x-ole-storage')

      expect(described_class.compatible?(file, '.doc')).to be(true)
      expect(described_class.compatible?(file, '.xls')).to be(true)
      expect(described_class.compatible?(file, '.docx')).to be(false)
    end

    it 'allows plain text for TXT and CSV but not PDF' do
      file = StringIO.new("Item,Quantity\nTest,2\n")

      expect(described_class.compatible?(file, '.txt')).to be(true)
      expect(described_class.compatible?(file, '.csv')).to be(true)
      expect(described_class.compatible?(file, '.pdf')).to be(false)
    end

    it 'rejects a recognised type outside the allowlist' do
      file = StringIO.new('<html><body>Sample</body></html>')

      expect(described_class.compatible?(file, '.txt')).to be(false)
    end
  end
end
