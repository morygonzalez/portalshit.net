# frozen_string_literal: true

require 'rspec'
require_relative '../../lib/lokka/middleware/homepage_profile'

RSpec.describe Lokka::Middleware::HomepageProfile do
  let(:records) { [] }
  let(:rack_env) { { 'REQUEST_METHOD' => 'GET', 'PATH_INFO' => '/', 'QUERY_STRING' => '' } }
  let(:response) { [200, { 'content-type' => 'text/html' }, ['ok']] }

  it 'records SQL, rendering phases and fragment state without changing the response' do
    app = lambda do |request|
      profile = request.fetch('lokka.homepage_profile')
      profile.measure(:render_total) do
        profile.cache(:popular_articles, 'miss')
        ActiveSupport::Notifications.instrument('sql.active_record', name: 'Post Load') {}
        ActiveSupport::Notifications.instrument('sql.active_record', name: 'Post Load', cached: true) {}
        ActiveSupport::Notifications.instrument('sql.active_record', name: 'SCHEMA') {}
        Thread.new { ActiveSupport::Notifications.instrument('sql.active_record', name: 'Other') {} }.join
      end
      response
    end
    middleware = described_class.new(app, logger: ->(record) { records << record })

    expect(middleware.call(rack_env)).to equal(response)
    expect(records.size).to eq(1)
    expect(records.first).to include(status: 200, format: 'html', query: false, sql_count: 1)
    expect(records.first[:phases_ms]).to have_key(:render_total)
    expect(records.first[:cache]).to eq(popular_articles: 'miss')
    expect(rack_env).not_to have_key('lokka.homepage_profile')
  end

  it 'keeps the stdout prefix and JSON record fields used by existing log extraction' do
    middleware = described_class.new(->(_) { response })

    expect { middleware.call(rack_env) }.to output(/\Ahomepage_profile \{.*\}\n\z/).to_stdout
  end

  it 'does not profile other routes or methods' do
    middleware = described_class.new(->(_) { response }, logger: ->(record) { records << record })
    middleware.call(rack_env.merge('PATH_INFO' => '/popular'))
    middleware.call(rack_env.merge('REQUEST_METHOD' => 'POST'))
    expect(records).to be_empty
  end

  it 'cleans up and does not mask application errors' do
    middleware = described_class.new(->(_) { raise 'application error' }, logger: ->(_) { raise 'logging error' })
    expect { middleware.call(rack_env) }.to raise_error('application error')
    expect(rack_env).not_to have_key('lokka.homepage_profile')
  end
end
