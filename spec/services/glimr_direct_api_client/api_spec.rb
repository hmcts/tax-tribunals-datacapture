require 'spec_helper'

class DummyClass
  include GlimrDirectApiClient::Api

  def endpoint
    '/endpoint'
  end

  def request_body
    { parameter: 'parameter' }
  end
end

RSpec.describe GlimrDirectApiClient::Api do
  let(:subject) { DummyClass.new }

  context 'with the preview stub enabled' do
    before do
      allow(ENV).to receive(:[]).and_call_original
      allow(ENV).to receive(:[]).with('GLIMR_PREVIEW_STUB').and_return('true')
      expect(RestClient::Request).not_to receive(:execute)
    end

    it 'reports GLiMR as available' do
      expect(GlimrDirectApiClient::Available.call).to be_available
    end

    it 'returns a unique synthetic case reference and confirmation code' do
      params = { jurisdictionId: 8, onlineMappingCode: 'test' }
      first = GlimrDirectApiClient::RegisterNewCase.call(params).response_body
      second = GlimrDirectApiClient::RegisterNewCase.call(params).response_body

      expect(first).to include(tribunalCaseNumber: a_string_starting_with('PREVIEW/'),
                               confirmationCode: a_string_matching(/\A[0-9A-F]{6}\z/))
      expect(second[:tribunalCaseNumber]).not_to eq(first[:tribunalCaseNumber])
    end
  end

  describe '#post' do
    let(:body) { { response: 'response' } }

    before do
      # stub ENV
      allow(ENV).to receive(:fetch).with('GLIMR_API_URL')
        .and_return('https://glimr-api.taxtribunals.dsd.io/Live_API/api/tdsapi')
      allow(ENV).to receive(:fetch).with('GLIMR_DIRECT_API_URL')
        .and_return('https://glimr-api.taxtribunals.dsd.io/Live_API/api/tdsapi2')
      allow(ENV).to receive(:fetch).with('GLIMR_DIRECT_ENABLED', 'false')
        .and_return('true')
      allow(ENV).to receive(:fetch).with('GLIMR_AUTHORIZATION_KEY', '').and_return('key')
      allow(ENV).to receive(:fetch).with('GLIMR_REGISTER_NEW_CASE_TIMEOUT_SECONDS', 32).and_return('32')
      allow(ENV).to receive(:fetch).with('GLIMR_API_DEBUG', '').and_return('false')
      stub_request(:post, /endpoint$/)
        .to_return(status: 200, body: body.to_json)
    end

    it 'sends request_body as JSON' do
      expect(subject).to receive(:make_request)
        .with("https://glimr-api.taxtribunals.dsd.io/Live_API/api/tdsapi2/endpoint",
              { parameter: 'parameter' }.to_json)
      subject.post
    end

    it 'sets the response_body from the #post call' do
      subject.post
      expect(subject.response_body).to eq({ response: 'response' })
    end

    it 'raises Unavailable when GLiMR returns HTTP 404' do
      stub_request(:post, /endpoint$/).to_return(status: 404)
      expect { subject.post }.to raise_error(GlimrDirectApiClient::Unavailable, '404')
    end

    context 'timeout' do
      before do
        allow(ENV).to receive(:[]).and_call_original
        stub_request(:post, /endpoint$/).to_timeout
      end

      it 'raises Unavailable "timed out"' do
        allow(ENV).to receive(:[]).with('GLIMR_TIMEOUT_DNS_DIAGNOSTICS').and_return(nil)
        expect(Addrinfo).not_to receive(:getaddrinfo)
        expect { subject.post }.to raise_error(GlimrDirectApiClient::Unavailable, 'timed out')
      end

      context 'with preview DNS diagnostics' do
        before do
          allow(ENV).to receive(:[]).with('GLIMR_TIMEOUT_DNS_DIAGNOSTICS').and_return('true')
        end

        { 'true' => 'GLIMR_DIRECT_API_URL', 'false' => 'GLIMR_API_URL' }.each do |flag, source|
          it "logs only the hostname and resolved addresses for #{source}" do
            host = "#{flag}.example.test"
            allow(ENV).to receive(:fetch).with('GLIMR_DIRECT_ENABLED', 'false').and_return(flag)
            allow(ENV).to receive(:fetch).with(source).and_return("https://#{host}/private")
            expect(Addrinfo).to receive(:getaddrinfo).with(host, nil, nil, :STREAM, timeout: 2)
              .and_return([Addrinfo.ip('192.0.2.10'), Addrinfo.ip('2001:db8::1')])
            expect(Rails.logger).to receive(:warn)
              .with("GLiMR timeout: source=#{source} host=#{host} resolved_ips=192.0.2.10,2001:db8::1")
            expect { subject.post }.to raise_error(GlimrDirectApiClient::Unavailable, 'timed out')
          end
        end

        it 'preserves the request timeout if DNS fails' do
          allow(Addrinfo).to receive(:getaddrinfo).and_raise(SocketError, 'private detail')
          expect(Rails.logger).to receive(:warn)
            .with('GLiMR timeout: source=GLIMR_DIRECT_API_URL host=glimr-api.taxtribunals.dsd.io dns_error=SocketError')
          expect { subject.post }.to raise_error(GlimrDirectApiClient::Unavailable, 'timed out')
        end
      end
    end
  end

  describe 'configuration' do
    it 'fetches the glimr api endpoint from ENV, sets default if not available' do
      allow(ENV).to receive(:fetch).with('GLIMR_DIRECT_ENABLED', 'false')
        .and_return('true')
      expect(ENV).to receive(:fetch)
        .with('GLIMR_DIRECT_API_URL')
      subject.send(:api_url)
    end
  end

  describe 'REST client' do
    before do
      allow(ENV).to receive(:fetch).with('GLIMR_API_URL').and_return('https://glimr-api-emulator.herokuapp.com/Live_API/api/tdsapi/')
      allow(ENV).to receive(:fetch).with('GLIMR_DIRECT_API_URL').and_return('https://glimr-api-emulator.herokuapp.com/Live_API/api/tdsapi/')
      allow(ENV).to receive(:fetch).with('GLIMR_DIRECT_ENABLED', 'false')
        .and_return('true')
      allow(ENV).to receive(:fetch).with('GLIMR_AUTHORIZATION_KEY', '').and_return('key')
      allow(ENV).to receive(:fetch).with('GLIMR_REGISTER_NEW_CASE_TIMEOUT_SECONDS', 32).and_return('32')
      allow(ENV).to receive(:fetch).with('GLIMR_API_DEBUG', '').and_return('false')
      stub_request(:post, /endpoint$/)
        .to_return(status: 200, body: {response: 'response'}.to_json)
    end

    it 'sends the correct headers' do
      headers = { 'Content-Type' => 'application/json', 'Accept' => 'application/json', 'Authorization' => 'apikey key' }
      expect(RestClient::Request).to receive(:execute).with(hash_including(headers:)).and_call_original
      subject.post
    end

    describe 'parsing the JSON response' do
      let(:parsed_response) { instance_double(Hash, key?: false, empty?: false) }

      before do
        stub_request(:post, /endpoint$/)
          .to_return(status: 200, body: {response: 'response'}.to_json)
        allow(JSON).to receive(:parse).and_return(parsed_response)
      end

      it 'symbolizes the keys' do
        expect(JSON).to receive(:parse).with(anything, symbolize_names: true)
        subject.post
      end
    end

  end

end
