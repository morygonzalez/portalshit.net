# frozen_string_literal: true

require 'rack'
require_relative '../../../lib/lokka/middleware/force_utf8'

describe Lokka::Middleware::ForceUtf8 do
  let(:app) { double('app') }
  let(:request) { Rack::MockRequest.new(described_class.new(app)) }

  it 'rejects invalid UTF-8 before Sinatra decodes route captures' do
    expect(app).not_to receive(:call)
    %w[/%c0 /%c0/ /a/%E3%81].each do |path|
      expect(request.get(path).status).to eq(400)
    end
  end

  it 'rejects invalid raw path bytes' do
    expect(app).not_to receive(:call)
    expect(request.get('/', 'PATH_INFO' => "/\xC0".b).status).to eq(400)
  end

  it 'preserves encoded Japanese paths and decodes only once for validation' do
    path = '/%E5%B1%B1/%25c0'
    expect(app).to receive(:call).with(hash_including('PATH_INFO' => path)).and_return([200, {}, ['ok']])
    expect(request.get(path).status).to eq(200)
  end
end
