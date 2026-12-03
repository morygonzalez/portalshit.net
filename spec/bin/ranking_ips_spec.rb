# frozen_string_literal: true

require 'open3'
require 'rbconfig'
require 'tmpdir'
require 'rspec'

describe 'Ranking IP exclusions' do
  let(:script) { File.expand_path('../../bin/lib/ranking_ips.rb', __dir__) }
  let(:article) { '/2026/10/03/an-article' }

  def log(peer, forwarded, path = article)
    "forwardedfor:#{forwarded}\trequest_uri:#{path}\tremote_addr:#{peer}\n"
  end

  def run_filter(*args, input:, ignored: nil)
    output, error, status = Open3.capture3(
      { 'IGNORE_IPS' => ignored }, RbConfig.ruby, script, *args, stdin_data: input
    )
    expect(status.success?).to eq(true), error
    expect(error).to be_empty
    output
  end

  it 'uses only the final forwarded IP from Cloudflare and compares addresses exactly' do
    skipped = [
      log('104.16.0.10', '203.0.113.10'),
      log('2606:4700::1234', '198.51.100.19, 2001:DB8:0000::1', '/search/?query=skip'),
      log('203.0.113.10', '198.51.100.19')
    ]
    kept = [
      log('104.16.0.10', '203.0.113.10, 203.0.113.100'),
      log('203.0.113.100', '203.0.113.10'),
      log('104.16.0.10', '203.0.113.10, -'),
      log('-', '203.0.113.10'),
      "request_uri:#{article}\tuseragent:remote_addr:203.0.113.10\n"
    ]

    Dir.mktmpdir do |directory|
      file = File.join(directory, 'ignore_ips.txt')
      File.write(file, "# Personal IP\n2001:db8::1\n")
      expect(run_filter('exclude', file, input: (skipped + kept).join, ignored: '203.0.113.10'))
        .to eq(kept.join)
    end
  end

  it 'keeps all rows when the private list and environment setting are absent' do
    Dir.mktmpdir do |directory|
      input = log('104.16.0.10', '-') + "unrecognized log\n"
      expect(run_filter('exclude', File.join(directory, 'missing'), input: input)).to eq(input)
    end
  end

  it 'combines automatic and manual lists with temporary environment exclusions' do
    Dir.mktmpdir do |directory|
      manual = File.join(directory, 'ignore_ips.txt')
      automatic = File.join(directory, 'ignore_ips.auto.txt')
      File.write(manual, "2001:db8::1\n")
      File.write(automatic, "203.0.113.10\n")
      kept = log('203.0.113.100', '-')
      input = log('2001:db8::1', '-') + log('104.16.0.10', '203.0.113.10') +
              log('198.51.100.19', '-') + kept

      expect(run_filter('exclude', manual, automatic, input: input, ignored: '198.51.100.19')).to eq(kept)
    end
  end

  it 'counts a client across direct connections and Cloudflare, skipping unresolved rows' do
    input = [
      log('203.0.113.10', '-'),
      log('104.16.0.10', '203.0.113.100, 203.0.113.10'),
      log('104.16.0.10', ''),
      log('198.51.100.19', '203.0.113.10')
    ].join

    expect(run_filter('count', input: input)).to eq("2 203.0.113.10\n1 198.51.100.19\n")
  end
end
