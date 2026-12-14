# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Search do
  # Tantiny::Index は開くたびにファイルディスクリプタと mmap を消費するので、
  # 1 プロセスに 1 つだけであることを固定する。以前は Sinatra の
  # set :search_index に proc を渡しており、参照するたびに開き直る形だった。
  describe '.index' do
    around do |example|
      Search.instance_variable_set(:@index, nil)
      example.run
      Search.instance_variable_set(:@index, nil)
    end

    it 'returns the same object every time' do
      allow(Search).to receive(:build_index).and_return(Object.new)

      expect(Search.index).to equal(Search.index)
    end

    it 'builds the index only once no matter how many times it is read' do
      allow(Search).to receive(:build_index).and_return(Object.new)

      5.times { Search.index }

      expect(Search).to have_received(:build_index).once
    end

    it 'builds the index only once under concurrent access' do
      # 生成に時間がかかる状況を作り、ロックが無ければ複数スレッドが
      # それぞれ開いてしまうことを検出する。
      allow(Search).to receive(:build_index) do
        sleep 0.01
        Object.new
      end

      results = Queue.new
      Array.new(8) { Thread.new { results << Search.index } }.each(&:join)
      indexes = Array.new(results.size) { results.pop }

      expect(indexes.uniq.size).to eq 1
    end
  end

  describe 'rebuilding the index' do
    around do |example|
      @index_path = Dir.mktmpdir('search-spec')
      original_index = Search.instance_variable_get(:@index)
      original_version = Search.instance_variable_get(:@loaded_rebuild)
      Search.instance_variable_set(:@index, nil)
      example.run
    ensure
      Search.instance_variable_set(:@index, original_index)
      Search.instance_variable_set(:@loaded_rebuild, original_version)
      FileUtils.remove_entry(@index_path, true)
    end

    before do
      allow(Lokka::App).to receive(:search_index_path).and_return(@index_path)
      stub_const('Search::BATCH_SIZE', 2)
    end

    def insert_posts(*titles)
      Entry.insert_all!(titles.map { |title| { type: 'Post', title: title, body: title } })
      Entry.reorder(:id).to_a
    end

    def segment_count
      JSON.parse(File.read(File.join(@index_path, 'meta.json'))).fetch('segments').size
    end

    it 'replaces the original segments in batches and reloads a warm reader once' do
      posts = insert_posts(*Array.new(5, 'Original'))
      posts.each { |post| Search.add(post) }
      reader = Search.index
      expect(Search.query('Original')).to match_array(posts.map { |post| post.id.to_s })
      expect(segment_count).to eq(5)

      Entry.update_all(title: 'Rebuilt', body: 'Rebuilt')
      expect(Search.rebuild).to be(true)
      expect(Search.rebuild).to be(false)
      expect(segment_count).to be <= 3
      expect(reader).to receive(:reload).once.and_call_original
      expect(Search.query('Rebuilt')).to match_array(posts.map { |post| post.id.to_s })
      expect(Search.query('Original')).to be_empty
      expect(Search.index).to equal(reader)
    end

    it 'retries a failed forced rebuild on the next ordinary run' do
      insert_posts('Earth', 'Mars', 'Saturn')
      expect(Search.rebuild).to be(true)
      failure = true
      allow(Tokenizer).to receive(:run).and_wrap_original do |run, value|
        raise 'tokenization failed' if failure && value == 'Saturn'

        run.call(value)
      end

      expect { Search.rebuild(force: true) }.to raise_error('tokenization failed')
      expect(File).not_to exist(File.join(@index_path, '.last-rebuild'))
      failure = false
      expect(Search.rebuild).to be(true)
      expect(Search.query('Saturn').length).to eq(1)
    end

    it 'indexes the current published record when a save holds an older copy' do
      post = insert_posts('Original').first
      Entry.where(id: post.id).update_all(title: 'Current', body: 'Current')

      Search.add(post)

      expect(Search.query('Current')).to eq([post.id.to_s])
      expect(Search.query('Original')).to be_empty
    end
  end

  describe '#search_type' do
    it 'returns :tag for tag: prefix' do
      expect(Search.new('tag:ruby').search_type).to eq(:tag)
    end

    it 'returns :tag for tags: prefix' do
      expect(Search.new('tags:ruby,rails').search_type).to eq(:tag)
    end

    it 'returns :category for category: prefix' do
      expect(Search.new('category:tech').search_type).to eq(:category)
    end

    it 'returns :all for plain text' do
      expect(Search.new('hello world').search_type).to eq(:all)
    end
  end

  describe '#query_type' do
    it 'returns :term_query for tag without spaces' do
      expect(Search.new('tag:ruby').query_type).to eq(:term_query)
    end

    it 'returns :phrase_query for tag with spaces' do
      expect(Search.new('tag:ruby on rails').query_type).to eq(:phrase_query)
    end

    it 'returns :phrase_query for tags with spaces' do
      expect(Search.new('tags:ruby, rails').query_type).to eq(:phrase_query)
    end

    it 'returns :facet_query for category' do
      expect(Search.new('category:tech').query_type).to eq(:facet_query)
    end

    it 'returns :smart_query for plain text' do
      expect(Search.new('hello world').query_type).to eq(:smart_query)
    end
  end

  describe '#keywords' do
    context 'tag search' do
      it 'splits by comma and lowercases' do
        search = Search.new('tag:Ruby,Rails,JS')
        expect(search.keywords).to eq(%w[ruby rails js])
      end

      it 'strips whitespace from tag names' do
        search = Search.new('tags:ruby , rails')
        expect(search.keywords).to eq(%w[ruby rails])
      end

      it 'returns empty array when no tags after prefix' do
        search = Search.new('tag:')
        expect(search.keywords).to eq([])
      end
    end

    context 'category search' do
      it 'prepends / to category name' do
        search = Search.new('category:tech')
        expect(search.keywords).to eq(['/tech'])
      end
    end

    context 'full text search' do
      it 'tokenizes query via Tokenizer' do
        allow(Tokenizer).to receive(:run).with('hello world').and_return(%w[hello world])
        search = Search.new('hello world')
        expect(search.keywords).to eq(['hello world'])
      end

      it 'falls back to raw query when tokenizer returns empty' do
        allow(Tokenizer).to receive(:run).with('test').and_return([])
        search = Search.new('test')
        expect(search.keywords).to eq(['test'])
      end

      it 'strips quotes from raw query fallback' do
        allow(Tokenizer).to receive(:run).with('"exact phrase"').and_return([])
        search = Search.new('"exact phrase"')
        expect(search.keywords).to eq(['exact phrase'])
      end
    end
  end

  describe '#fields' do
    it 'returns :tags for tag search' do
      expect(Search.new('tag:ruby').fields).to eq(:tags)
    end

    it 'returns :category for category search' do
      expect(Search.new('category:tech').fields).to eq(:category)
    end

    it 'returns multiple fields for full text search' do
      expect(Search.new('hello').fields).to eq(%i[title title_tokenized body category_tokenized tags])
    end
  end
end
