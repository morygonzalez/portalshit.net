# frozen_string_literal: true

require_relative 'spec_helper'
require 'lokka/refresh_homepage_caches'
require 'lokka/middleware/page_profile'
require 'tmpdir'

describe 'Generated homepage caches' do
  around do |example|
    Dir.mktmpdir do |root|
      @cache_root = root
      example.run
    end
  end

  let(:keywords) { Lokka::GeneratedCache.popular_keywords(@cache_root) }
  let(:articles) { Lokka::GeneratedCache.popular_articles(@cache_root, :ja) }
  let(:records) { [] }

  def app
    @app ||= Lokka::Middleware::PageProfile.new(Lokka::App, sample_rate: 0, logger: ->(record) { records << record })
  end

  def article_html
    Nokogiri::HTML(last_response.body).css('#popular_entries .entries-list').to_html
  end

  def modal_keywords
    JSON.parse(Nokogiri::HTML(last_response.body).at_css('#search_form')['data-popular-keywords'])
  end

  before do
    create(:site, theme: 'portalshit')
    allow(Lokka::OnThisDayPost).to receive(:new).and_return(instance_double(Lokka::OnThisDayPost, find: nil))
    allow(Lokka::GeneratedCache).to receive(:popular_articles).and_wrap_original do |method, _, locale|
      method.call(@cache_root, locale)
    end
    allow(Lokka::GeneratedCache).to receive(:popular_keywords).and_wrap_original do |method, _|
      method.call(@cache_root)
    end
  end

  it 'renders live on a miss and serves equivalent stale HTML and cached keywords without generating them' do
    post = create(:post, title: 'Ranking example', summary: 'Original summary')
    post.bookmark_count = 5
    post.bookmark_url = 'https://b.hatena.ne.jp/example'
    allow(Entry).to receive(:popular).and_return([post])
    allow(Entry).to receive(:hotentry).and_return([post])
    expect(Search).not_to receive(:query)

    get '/', {}, 'HTTP_ACCEPT_LANGUAGE' => 'ja'
    expect(last_response.status).to eq(200)
    expect(modal_keywords).to eq([])
    fallback = article_html
    expect(fallback).to include('Ranking example', 'Original summary', post.bookmark_url)
    expect(records.last).to include(event: 'page_profile', page_type: :homepage, path: '/')
    expect(records.last[:cache]).to include(popular_articles: 'miss', search_modal: 'miss')

    renderer = Lokka::RefreshHomepageCaches::Renderer.new!
    theme = Theme.new(Lokka::App.theme, '')
    articles.refresh! { I18n.with_locale(:ja) { renderer.popular_articles(theme) } }
    keywords.refresh! { ['京都', 'Ruby'] }
    path = File.join(@cache_root, 'tmp/generated_fragments/popular-articles-ja.json')
    old = Time.now - 7200
    File.utime(old, old, path)
    expect(Entry).not_to receive(:popular)
    expect(Entry).not_to receive(:hotentry)

    get '/', {}, 'HTTP_ACCEPT_LANGUAGE' => 'ja'
    expect(last_response.status).to eq(200)
    expect(article_html).to eq(fallback)
    expect(modal_keywords).to eq(['京都', 'Ruby'])
    expect(records.last[:cache]).to include(popular_articles: 'hit', popular_articles_stale: true, search_modal: 'hit')
    expect(records.last[:phases_ms]).to include(:load_posts, :on_this_day_query, :render_total, :recent_cards,
                                             :popular_articles, :search_modal, :layout)

    get '/categories'
    expect(last_response.status).to eq(200)
    expect(modal_keywords).to eq(['京都', 'Ruby'])
  end

  it 'keeps the page available when both snapshots are corrupt and the article ranking is unavailable' do
    articles.refresh! { '<section>old</section>' }
    keywords.refresh! { ['old'] }
    Dir.glob(File.join(@cache_root, 'tmp/generated_fragments/*.json')).each { |path| File.write(path, 'broken') }
    allow(Entry).to receive(:popular).and_raise(Errno::ENOENT)
    expect(Search).not_to receive(:query)

    get '/', {}, 'HTTP_ACCEPT_LANGUAGE' => 'ja'
    expect(last_response.status).to eq(200)
    expect(article_html).to be_empty
    expect(modal_keywords).to eq([])
  end

  it 'refreshes localized articles and ranked keywords and retains them after generation fails' do
    index = File.join(@cache_root, 'index')
    FileUtils.mkdir_p(index)
    FileUtils.touch(File.join(index, 'meta.json'))
    allow(Lokka::App).to receive(:search_index_path).and_return(index)
    allow(Lokka::HatenaBookmarkCache).to receive(:new).and_return(
      instance_double(Lokka::HatenaBookmarkCache, read: { 'example' => {} })
    )
    allow(I18n).to receive(:available_locales).and_return([:en, :ja])
    allow(Entry).to receive(:popular).once.and_return([])
    allow(Entry).to receive(:hotentry).once.and_return([])
    allow_any_instance_of(PopularKeywords).to receive(:lines).and_return("10 KYOTO!\n20 Ruby\n30 empty\n5 x\n")
    allow(Search).to receive(:query).with('kyoto').and_return([1])
    allow(Search).to receive(:query).with('ruby').and_return([1])
    allow(Search).to receive(:query).with('empty').and_return([])
    job = Lokka::RefreshHomepageCaches.new

    expect { expect(job.run).to be(true) }.to output(/popular_keywords refreshed/).to_stdout
    japanese = articles.read.value
    english = Lokka::GeneratedCache.popular_articles(@cache_root, :en).read.value
    expect(japanese).not_to eq(english)
    expect(japanese).to include(I18n.t('popular_entries_recent', locale: :ja))
    expect(english).to include(I18n.t('popular_entries_recent', locale: :en))
    expect(keywords.read.value).to eq(%w[ruby kyoto])

    get '/', {}, 'HTTP_ACCEPT_LANGUAGE' => 'en'
    expect(last_response.status).to eq(200)
    expect(article_html).to include(I18n.t('popular_entries_recent', locale: :en))

    get '/', {}, 'HTTP_ACCEPT_LANGUAGE' => 'ja'
    expect(last_response.status).to eq(200)
    expect(article_html).to include(I18n.t('popular_entries_recent', locale: :ja))

    allow(Entry).to receive(:popular).and_raise(Errno::ENOENT)
    allow(Search).to receive(:query).and_raise(Tantiny::TantivyError, 'index unavailable')
    expect { expect(job.run).to be(false) }.to output(/popular_keywords failed/).to_stdout
    expect(articles.read.value).to eq(japanese)
    expect(keywords.read.value).to eq(%w[ruby kyoto])
  end
end
