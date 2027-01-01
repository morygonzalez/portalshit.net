# frozen_string_literal: true

require_relative 'spec_helper'
require 'tmpdir'

describe 'Page profiling' do
  let(:records) { [] }
  let!(:site) { create(:site, theme: 'portalshit', per_page: 1) }
  let!(:category) { create(:category) }
  let!(:article) { create(:post_with_slug, category: category, tag_collection: '計測', body: '<p>本文</p>') }

  def app
    @app ||= Lokka::Middleware::PageProfile.new(Lokka::App, sample_rate: 1, logger: ->(record) { records << record })
  end

  it 'profiles category HTML and Unicode tag Markdown with pagination' do
    create(:post, category: category, tag_collection: '計測', created_at: article.created_at - 1.day)

    get category.link
    expect(last_response).to be_ok
    expect(records.last).to include(page_type: :category, path: category.link, status: 200, format: 'html')
    expect(records.last[:phases_ms]).to include(:category_lookup, :load_posts, :prepare_excerpts, :pagination,
                                               :list_cards, :list_excerpts, :comment_count, :layout, :search_modal)

    get '/tags/%E8%A8%88%E6%B8%AC', {}, 'HTTP_ACCEPT' => 'text/markdown'
    expect(last_response).to be_ok
    expect(last_response.body).to include('page=2')
    expect(records.last).to include(page_type: :tag, path: '/tags/計測', status: 200, format: 'markdown')
    expect(records.last[:phases_ms]).to include(:tag_lookup, :load_posts, :pagination, :list_excerpts, :render_total)
  end

  it 'profiles standard and custom article requests' do
    get article.link
    expect(last_response).to be_ok
    expect(records.last).to include(page_type: :entry, path: article.link, status: 200, format: 'html')
    expect(records.last[:phases_ms]).to include(:render_total, :entry_lookup, :article_body, :comments, :related_entries,
                                               :adjacent_entries, :metadata, :ogp_metadata, :layout)

    Option.permalink_enabled = 'true'
    Option.permalink_format = '/%year%/%monthnum%/%day%/%slug%'
    get article.link, {}, 'HTTP_ACCEPT' => 'text/markdown'
    expect(last_response).to be_ok
    expect(records.last).to include(page_type: :entry, path: article.link, status: 200, format: 'markdown')
    expect(records.last[:phases_ms]).to include(:render_total, :permalink_fix, :permalink_lookup, :article_body)
    expect(records.last[:phases_ms]).not_to have_key(:layout)
  end

  [true, false].each do |has_referrers|
    it "caches the referrer lookup when the result is #{has_referrers ? 'populated' : 'empty'}" do
      if has_referrers
        create(:post, category: category, title: 'Linking article', body: %(<a href="#{article.link}">link</a>))
      end

      Dir.mktmpdir do |cache_dir|
        allow(Lokka::App).to receive(:cache_fragments_output_dir).and_return(cache_dir)

        %w[miss hit].each do |cache_state|
          get article.link

          expect(last_response).to be_ok
          section = Nokogiri::HTML(last_response.body).at_css('section.referrers')
          expect(!section.nil?).to eq(has_referrers)
          expect(section.text).to include('Linking article') if has_referrers
          expect(records.last[:cache][:referrers]).to eq(cache_state)
          expect(records.last[:phases_ms].key?(:referrers_lookup)).to eq(cache_state == 'miss')
        end
      end
    end
  end

  it 'attributes worker cache observations to the request without recording external URLs' do
    article.update!(body: '<p><a href="https://external.example/sensitive">link</a></p>')
    fetcher = instance_double(Lokka::OGP::Fetcher)
    allow(Lokka::OGP::Fetcher).to receive(:new).with('https://external.example/sensitive').and_return(fetcher)
    allow(fetcher).to receive(:cached_html) do |&observe|
      observe.call(:miss)
      observe.call(:network)
      nil
    end

    get article.link

    expect(last_response).to be_ok
    expect(records.last[:phases_ms]).to include(:ogp_remote_cards, :image_extraction)
    expect(records.last[:cache_counts]).to include(ogp_disk: { hit: 0, miss: 1 })
    expect(records.last[:counters]).to include(ogp_network_attempts: 1)
    expect(records.last.to_json).not_to include('external.example')
  end

  it 'records a failed lookup without logging a raw path or query values' do
    get '/tags/unknown-token?search=sensitive'
    expect(last_response.status).to eq(404)
    expect(records.last).to include(page_type: :tag, path: nil, status: 404, query: true)
    expect(records.last.to_json).not_to match(/unknown-token|sensitive/)
  end

  it 'leaves private article paths out of the log' do
    article.update!(draft: true)
    get article.link

    expect(records.last).to include(page_type: :entry, path: nil)
    expect(records.last.to_json).not_to include(article.slug)
  end
end
