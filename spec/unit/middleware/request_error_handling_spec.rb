# frozen_string_literal: true

require 'rack'
require 'rack/mock'
require 'rack/builder'
require 'sinatra/base'
require_relative '../../../lib/lokka/middleware/bad_request'
require_relative '../../../lib/lokka/middleware/reject_invalid_query_keys'
require_relative '../../../lib/lokka/middleware/exception_notifier'

describe 'Rack request error handling' do
  let(:notifier) { instance_double(ExceptionNotifier::SesNotifier, call: nil) }
  let(:inner_app) do
    Class.new(Sinatra::Base) do
      enable :method_override, :raise_errors
      disable :show_exceptions, :dump_errors, :protection
      set :host_authorization, { permitted_hosts: [] }
      use Lokka::Middleware::RejectInvalidQueryKeys

      post('/') { 'ok' }
      get('/failure') { raise ArgumentError, 'application failure' }
    end
  end
  let(:app) do
    Lokka::Middleware::ExceptionNotifier.new(Lokka::Middleware::BadRequest.new(inner_app))
  end
  let(:request) { Rack::MockRequest.new(app) }

  before do
    allow(ExceptionNotifier::SesNotifier).to receive(:new).and_return(notifier)
  end

  it 'turns an excessively long multipart boundary into 400 without notification' do
    response = request.post('/', 'CONTENT_TYPE' => "multipart/form-data; boundary=#{'x' * 100}",
                                 input: 'invalid')
    expect(response.status).to eq(400)
    expect(notifier).not_to have_received(:call)
  end

  it 'turns truncated multipart input into 400 without notification' do
    response = request.post('/', 'CONTENT_TYPE' => 'multipart/form-data; boundary=sample',
                                 input: "--sample\r\nContent-Disposition: form-data; name=\"field\"\r\n\r\n")
    expect(response.status).to eq(400)
    expect(notifier).not_to have_received(:call)
  end

  it 'returns 400 without a body for malformed HEAD requests' do
    failing_app = ->(_env) { raise Rack::Multipart::BoundaryTooLongError }
    response = Rack::MockRequest.new(Lokka::Middleware::BadRequest.new(failing_app)).head('/')
    expect(response.status).to eq(400)
    expect(response.body).to eq('')
  end

  it 'passes valid forms through' do
    expect(request.post('/', 'CONTENT_TYPE' => 'application/x-www-form-urlencoded', input: 'field=ok').status).to eq(200)
    expect(notifier).not_to have_received(:call)
  end

  it 'notifies and re-raises unexpected application errors exactly once' do
    expect { request.get('/failure') }.to raise_error(ArgumentError, 'application failure')
    expect(notifier).to have_received(:call).with(an_instance_of(ArgumentError), env: hash_including('PATH_INFO' => '/failure')).once
  end
end
