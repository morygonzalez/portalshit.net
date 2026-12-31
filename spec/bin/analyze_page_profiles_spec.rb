# frozen_string_literal: true

require 'json'
require 'open3'

RSpec.describe 'analyze_page_profiles.rb' do
  it 'combines old and new homepage records while keeping other page types separate' do
    script = File.expand_path('../../bin/analyze_page_profiles.rb', __dir__)
    common = { status: 200, format: 'html', query: false }
    old_homepage = common.merge(total_ms: 50)
    new_homepage = common.merge(total_ms: 70, event: 'page_profile', page_type: 'homepage', path: '/')
    category = common.merge(total_ms: 100, event: 'page_profile', page_type: 'category', path: '/category/photo')
    logs = [
      'Puma starting',
      "homepage_profile #{JSON.generate(old_homepage)}",
      JSON.generate(new_homepage),
      JSON.generate(category)
    ].join("\n")

    stdout, stderr, status = Open3.capture3(RbConfig.ruby, script, '--path', '/', stdin_data: logs)
    expect(status).to be_success
    expect(stderr).to be_empty
    summaries = stdout.lines.map { |line| JSON.parse(line) }
    expect(summaries.map { |row| row.fetch('page_type') }.uniq).to eq(['homepage'])
    overall = summaries.find { |row| row['speed'].nil? && row['cache_name'].nil? }
    expect(overall).to include('count' => 2, 'median_ms' => 60.0)
  end
end
