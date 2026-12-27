# frozen_string_literal: true

require 'rack'
require 'rack/mock'
require_relative '../../lib/lokka/exception_notifier_ses'

describe ExceptionNotifier::SesNotifier do
  let(:notifier) { described_class.new(to: 'test@example.com') }
  let(:client) { instance_double(Aws::SESV2::Client) }

  before do
    allow(Aws::SESV2::Client).to receive(:new).with(region: 'us-east-1').and_return(client)
  end

  it 'sends without database credentials or parsing the malformed request again' do
    exception = ArgumentError.new("invalid \xC0".b.force_encoding(Encoding::UTF_8))
    exception.set_backtrace(['/var/www/deploys/portalshit/releases/123/lib/app.rb:42'])
    env = Rack::MockRequest.env_for('/?secret=not-for-mail', method: 'POST', input: 'password=secret')
    expect(Rack::Request).not_to receive(:new)
    expect(client).to receive(:send_email) do |payload|
      simple = payload.fetch(:content).fetch(:simple)
      expect(simple.fetch(:subject).fetch(:data)).to include('ArgumentError (POST /)')
      body = simple.fetch(:body).fetch(:text).fetch(:data)
      expect(body).to be_valid_encoding
      expect(body).to include('app/lib/app.rb:42', 'Method: POST')
      expect(body).not_to include('password=secret', 'secret=not-for-mail')
      Struct.new(:message_id).new('ses-id')
    end
    expect { notifier.call(exception, env: env) }.to output(/sent: message_id=ses-id/).to_stderr
  end

  it 'logs an SES failure without masking the original error' do
    allow(client).to receive(:send_email).and_raise(StandardError, 'test send failure')
    expect { notifier.call(RuntimeError.new('original')) }.to output(/failed: StandardError: test send failure/).to_stderr
  end
end
