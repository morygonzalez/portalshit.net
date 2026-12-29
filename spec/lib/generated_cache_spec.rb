# frozen_string_literal: true

require 'rspec'
require 'tmpdir'
require_relative '../../lib/lokka/generated_cache'

RSpec.describe Lokka::GeneratedCache do
  around do |example|
    Dir.mktmpdir do |root|
      @root = root
      example.run
    end
  end

  let(:cache) { described_class.popular_keywords(@root) }
  let(:path) { File.join(@root, 'tmp/generated_fragments/popular-keywords.json') }

  it 'reads snapshots past the freshness window' do
    expect(cache.refresh! { ['京都'] }).to be(true)
    old = Time.now - 7200
    File.utime(old, old, path)

    snapshot = cache.read
    expect(snapshot.value).to eq(['京都'])
    expect(snapshot.stale?(3600)).to be(true)
  end

  it 'treats a missing, corrupt, or structurally valid but altered file as a miss' do
    expect(cache.read).to be_nil
    cache.refresh! { ['京都'] }
    File.write(path, File.read(path).sub('京都', '東京'))
    expect(cache.read).to be_nil
    File.write(path, '{"value":')
    expect(cache.read).to be_nil
  end

  it 'retains the snapshot after generation and publishing failures' do
    cache.refresh! { ['previous'] }

    expect { cache.refresh! { raise 'generation failed' } }.to raise_error('generation failed')
    expect { cache.refresh! { 'invalid value' } }.to raise_error(ArgumentError)
    allow(File).to receive(:rename).and_raise(Errno::ENOSPC)
    expect { cache.refresh! { ['new'] } }.to raise_error(Errno::ENOSPC)
    expect(cache.read.value).to eq(['previous'])
    expect(Dir.glob(File.join(File.dirname(path), '.refresh-*'))).to be_empty
  end

  it 'allows reads during an update and skips a competing writer' do
    cache.refresh! { ['previous'] }

    expect(cache.refresh! do
      reader = Thread.new { cache.read.value }
      expect(reader.value).to eq(['previous'])
      expect(cache.refresh! { raise 'competing generator ran' }).to be(false)
      ['new']
    end).to be(true)
    expect(cache.read.value).to eq(['new'])
  end
end
