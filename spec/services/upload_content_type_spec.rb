require 'spec_helper'

RSpec.describe UploadContentType do
  describe '.compatible?' do
    it 'does not accept a generic OLE signature without a matching document stream' do
      file = StringIO.new('legacy document')
      allow(Marcel::MimeType).to receive(:for).with(file).and_return('application/x-ole-storage')

      expect(described_class.compatible?(file, '.doc')).to be(false)
      expect(described_class.compatible?(file, '.xls')).to be(false)
      expect(described_class.compatible?(file, '.docx')).to be(false)
    end

    it 'allows plain text for TXT and CSV but not PDF' do
      file = StringIO.new("Item,Quantity\nTest,2\n")

      expect(described_class.compatible?(file, '.txt')).to be(true)
      expect(described_class.compatible?(file, '.csv')).to be(true)
      expect(described_class.compatible?(file, '.pdf')).to be(false)
    end

    ['.txt', '.csv'].each do |extension|
      context "with a #{extension} extension" do
        ['UTF-8', 'UTF-16LE', 'UTF-16BE'].each do |encoding|
          it "accepts #{encoding} with a BOM and preserves the original bytes" do
            bytes = "\uFEFFŵŷ\t£12\r\n".encode(encoding).b
            file = StringIO.new(bytes.dup)

            expect(described_class.compatible?(file, extension)).to be(true)
            expect(file.read).to eq(bytes)
          end
        end

        it 'accepts Windows-1252 without requiring a delimiter' do
          file = StringIO.new("“Café” £12".encode('Windows-1252').b)

          expect(described_class.compatible?(file, extension)).to be(true)
        end

        it 'accepts Welsh text without a BOM' do
          expect(described_class.compatible?(StringIO.new("ŵŷ\n".b), extension)).to be(true)
        end

        it 'rejects binary controls even after a long text prefix' do
          file = StringIO.new(("a" * 8192) + "\x00\x01")

          expect(described_class.compatible?(file, extension)).to be(false)
          expect(file.pos).to be_zero
        end

        it 'rejects an incomplete UTF-16 character rather than falling back to Windows-1252' do
          expect(described_class.compatible?(StringIO.new("\xFF\xFEa".b), extension)).to be(false)
        end

        it 'rejects malformed UTF-8 when a BOM explicitly declares UTF-8' do
          expect(described_class.compatible?(StringIO.new("\xEF\xBB\xBFa\xFF".b), extension)).to be(false)
        end
      end
    end

    it 'rejects a recognised type outside the allowlist' do
      file = StringIO.new('<html><body>Sample</body></html>')

      expect(described_class.compatible?(file, '.txt')).to be(false)
    end
  end
end
