# frozen_string_literal: true

require 'rspec'
require_relative '../../lib/lokka/middleware/page_profile'

RSpec.describe Lokka::Middleware::PageProfile do
  let(:records) { [] }
  let(:rack_env) { { 'REQUEST_METHOD' => 'GET', 'PATH_INFO' => '/category/example', 'QUERY_STRING' => '' } }
  let(:response) { [200, { 'content-type' => 'text/html' }, ['ok']] }

  def instrument_sql(**payload)
    ActiveSupport::Notifications.instrument('sql.active_record', payload) {}
  end

  it 'counts SQL and query-cache hits for only the sampling request Fiber' do
    app = lambda do |_|
      described_class.current.page_type = :category
      instrument_sql(name: 'Post Load', sql: 'sensitive')
      instrument_sql(name: 'Post Load', cached: true)
      instrument_sql(name: 'SCHEMA')
      Fiber.new { instrument_sql(name: 'Other Fiber') }.resume
      Thread.new { instrument_sql(name: 'Other thread') }.join
      response
    end
    middleware = described_class.new(app, sample_rate: 1, logger: ->(record) { records << record })

    expect(middleware.call(rack_env)).to equal(response)
    expect(records.first).to include(sql_count: 1, sql_cache_hits: 1)
    expect(records.first.to_json).not_to include('sensitive')
    expect(described_class.current).to be_nil
  end

  it 'isolates interleaved requests in Fibers on one thread' do
    app = lambda do |request|
      profile = described_class.current
      profile.page_type = :category
      profile.path = request['PATH_INFO']
      Fiber.yield
      instrument_sql
      instrument_sql if profile.path == '/category/other'
      response
    end
    middleware = described_class.new(app, sample_rate: 1, logger: ->(record) { records << record })
    first = Fiber.new { middleware.call(rack_env) }
    second = Fiber.new { middleware.call(rack_env.merge('PATH_INFO' => '/category/other')) }
    first.resume
    second.resume
    first.resume
    second.resume

    expect(records.map { |record| record[:sql_count] }).to eq([1, 2])
  end

  it 'skips disabled non-homepage, non-GET and unclassified requests' do
    classified = lambda do |_|
      described_class.current&.page_type = :category
      response
    end
    logger = ->(record) { records << record }
    described_class.new(classified, sample_rate: 0, logger: logger).call(rack_env)
    middleware = described_class.new(classified, sample_rate: 1, logger: logger)
    middleware.call(rack_env.merge('PATH_INFO' => '/admin'))
    middleware.call(rack_env.merge('REQUEST_METHOD' => 'POST', 'PATH_INFO' => '/'))
    middleware.call(rack_env.merge('REQUEST_METHOD' => 'POST'))
    described_class.new(->(_) { response }, sample_rate: 1, logger: logger).call(rack_env)

    expect(records).to be_empty
  end

  it 'writes homepage and category requests as the same plain JSON schema' do
    app = lambda do |request|
      profile = described_class.current
      if request['PATH_INFO'] != '/'
        profile.page_type = :category
        profile.path = request['PATH_INFO']
      end
      profile.measure(:render_total) { instrument_sql(name: 'Post Load') }
      response
    end

    homepage = described_class.new(app, sample_rate: 0)
    category = described_class.new(app, sample_rate: 1)
    valid_json_lines = satisfy do |stdout|
      home_record, category_record = stdout.lines.map { |line| JSON.parse(line) }
      expect(stdout.lines.size).to eq(2)
      expect(home_record).to include('event' => 'page_profile', 'page_type' => 'homepage', 'path' => '/',
                                     'sql_count' => 1, 'status' => 200, 'format' => 'html')
      expect(category_record).to include('event' => 'page_profile', 'page_type' => 'category',
                                         'path' => '/category/example', 'sql_count' => 1)
      expect(home_record.keys).to match_array(category_record.keys)
      expect(home_record.fetch('phases_ms')).to have_key('render_total')
      true
    end
    expect do
      expect(homepage.call(rack_env.merge('PATH_INFO' => '/'))).to equal(response)
      expect(category.call(rack_env)).to equal(response)
    end.to output(valid_json_lines).to_stdout
  end

  it 'preserves exceptions and clears the profile even when logging fails' do
    app = lambda do |_|
      described_class.current.page_type = :entry
      raise 'application error'
    end
    middleware = described_class.new(app, sample_rate: 1, logger: ->(_) { raise 'logging error' })

    expect { middleware.call(rack_env) }.to raise_error('application error')
    expect(described_class.current).to be_nil
  end
end
