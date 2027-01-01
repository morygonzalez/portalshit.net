# frozen_string_literal: true

require File.expand_path('../spec_helper', __dir__)
require 'rake'

RSpec.describe 'Similar entries embeddings' do
  let(:batch) do
    wrapper = Module.new
    Rake.with_application do
      load File.expand_path('../../lib/tasks/similar_entries.rake', __dir__), wrapper
    end
    Object.new.extend(wrapper)
  end

  around do |example|
    api_key = ENV['OPENAI_API_KEY']
    newrelic = ENV['NEWRELIC_AGENT_ENABLED']
    ENV['OPENAI_API_KEY'] = 'test'
    example.run
  ensure
    ENV['OPENAI_API_KEY'] = api_key
    ENV['NEWRELIC_AGENT_ENABLED'] = newrelic
  end

  it 'parses the embeddings JSON through the OpenAI response middleware' do
    stubs = Faraday::Adapter::Test::Stubs.new do |stub|
      stub.post('/v1/embeddings') do
        [200, { 'Content-Type' => 'application/json' }, '{"data":[{"index":0,"embedding":[0.12,0.34]}]}']
      end
    end
    allow(Faraday).to receive(:new).and_wrap_original do |original, *args, &block|
      original.call(*args, &block).tap { |connection| connection.adapter :test, stubs }
    end

    response = batch.send(:fetch_embeddings_with_retry, ['記事'], max_retries: 0)
    expect(response.dig('data', 0, 'embedding')).to eq([0.12, 0.34])
    stubs.verify_stubbed_calls
  end

  it 'requires an API key before building the batch client' do
    ENV.delete('OPENAI_API_KEY')
    expect { batch.send(:openai_client) }.to raise_error(KeyError, /OPENAI_API_KEY/)
  end
end
