# frozen_string_literal: true

require 'rspec'
require 'tmpdir'
require 'stringio'
require_relative '../../public/plugin/lokka-popular_entries/lib/lokka/popular_entries/hatena_bookmark_cache'

RSpec.describe Lokka::HatenaBookmarkCache do
  let(:ranking) { { 'example' => { bookmark_count: 12, bookmark_url: 'https://b.hatena.ne.jp/entry/s/portalshit.net/example' } } }

  around do |example|
    Dir.mktmpdir do |root|
      @root = root
      example.run
    end
  end

  let(:cache) { described_class.new(@root) }
  let(:path) { File.join(@root, 'tmp/popular_entries/hatena-bookmark.cache') }

  it 'returns an empty ranking without fetching when the cache does not exist' do
    expect(URI).not_to receive(:open)
    expect(cache.read).to eq({})
  end

  it 'reads the legacy cache regardless of age without a network request' do
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, Marshal.dump(ranking))
    File.utime(Time.at(0), Time.at(0), path)
    expect(URI).not_to receive(:open)
    expect(cache.read).to eq(ranking)
  end

  it 'refreshes the shared cache and preserves it when a later fetch fails' do
    allow(cache).to receive(:retrieve_bookmarks).and_return(ranking)
    expect(cache.refresh!).to eq(true)
    expect(cache.read).to eq(ranking)
    allow(cache).to receive(:retrieve_bookmarks).and_raise(IOError, 'offline')
    expect { cache.refresh! }.to raise_error(IOError)
    expect(cache.read).to eq(ranking)
  end

  it 'parses a single RSS item and persists the bookmark count' do
    xml = '<RDF><item><link>https://portalshit.net/2026/12/01/example</link><bookmarkcount>12</bookmarkcount></item></RDF>'
    allow(URI).to receive(:open).and_return(StringIO.new(xml))
    expect(cache.refresh!).to eq(true)
    expect(cache.read).to include('example' => {
      bookmark_count: 12,
      bookmark_url: 'https://b.hatena.ne.jp/entry/s/portalshit.net/2026/12/01/example'
    })
  end

  it 'does not replace a valid cache with an empty feed' do
    allow(cache).to receive(:retrieve_bookmarks).and_return(ranking, {})
    cache.refresh!
    expect { cache.refresh! }.to raise_error(ArgumentError)
    expect(cache.read).to eq(ranking)
  end

  it 'tolerates a corrupt cache without fetching' do
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, 'broken')
    expect(URI).not_to receive(:open)
    expect(cache.read).to eq({})
  end
end
