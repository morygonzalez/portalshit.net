# frozen_string_literal: true

require_relative 'spec_helper'

describe 'Webmention moderation' do
  include_context 'admin login'

  let(:article) { create(:post) }
  let(:source) { 'https://example.com/post' }
  let(:target) { "https://portalshit.net#{article.link}" }

  it 'queues a notification, verifies its link, and permits an authenticated approval' do
    2.times do
      post '/webmention', { source: source, target: target }
      expect(last_response.status).to eq(202)
    end
    expect(Mention.webmentions.count).to eq(1)
    mention = Mention.webmentions.first
    expect(mention.verification_status).to eq('pending')

    fetcher = instance_double(Lokka::Webmention::Fetcher)
    allow(Lokka::Webmention::Fetcher).to receive(:new).and_return(fetcher)
    allow(fetcher).to receive(:get).with(source).
      and_return([200, %(<title>&lt;script&gt;</title><a href="#{target}">reference</a>), URI(source)])
    Lokka::Webmention.verify_due
    expect(mention.reload).to have_attributes(verification_status: 'verified', moderation_status: 'pending')

    get '/admin/webmentions'
    expect(last_response).to be_ok
    expect(last_response.body).to include('&lt;script&gt;')
    token = Nokogiri::HTML(last_response.body).at_css('input[name="csrf_token"]')['value']

    post "/admin/webmentions/#{mention.id}", { decision: 'approved' }
    expect(last_response.status).to eq(403)
    post "/admin/webmentions/#{mention.id}", { decision: 'approved', csrf_token: token }
    expect(last_response.status).to eq(303)
    expect(mention.reload.moderation_status).to eq('approved')

    post '/webmention', { source: source, target: target.sub('https://portalshit.net', 'http://www.portalshit.net') }
    allow(fetcher).to receive(:get).with(source).
      and_return([200, %(<base href="https://portalshit.net/"><a href="#{article.link.delete_prefix('/')}">reference</a>), URI(source)])
    Lokka::Webmention.verify_due
    expect(mention.reload.verification_status).to eq('verified')

    post '/webmention', { source: source, target: target }
    allow(fetcher).to receive(:get).with(source).and_return([410, nil, URI(source)])
    Lokka::Webmention.verify_due
    expect(mention.reload.verification_status).to eq('deleted')
  end

  it 'emails the article author after the first successful verification' do
    article
    client = Aws::SESV2::Client.new(stub_responses: true)
    allow(Aws::SESV2::Client).to receive(:new).and_return(client)
    allow(Lokka).to receive(:test?).and_return(false)
    fetcher = instance_double(Lokka::Webmention::Fetcher)
    allow(Lokka::Webmention::Fetcher).to receive(:new).and_return(fetcher)

    post '/webmention', { source: source, target: target }
    expect(last_response.status).to eq(202)
    expect(client.api_requests).to be_empty

    allow(fetcher).to receive(:get).with(source).and_return([503, nil, URI(source)])
    Lokka::Webmention.verify_due
    expect(client.api_requests).to be_empty

    mention = Mention.webmentions.first
    mention.update!(verify_after: 1.second.ago)
    allow(fetcher).to receive(:get).with(source).
      and_return([200, %(<a href="#{target}">reference</a>), URI(source)])
    Lokka::Webmention.verify_due
    expect(mention.reload.verification_status).to eq('verified')
    expect(client.api_requests.size).to eq(1)
    params = client.api_requests.first.fetch(:params)
    expect(params.fetch(:destination)).to eq(to_addresses: [article.user.email])
    expect(params.dig(:content, :simple, :body, :text, :data)).to include(article.title, source, '/admin/webmentions')

    post '/webmention', { source: source, target: target }
    Lokka::Webmention.verify_due
    expect(client.api_requests.size).to eq(1)
  end

  it 'lists failed outgoing notifications and supports an authenticated retry' do
    article.update!(body: '<a href="https://example.com/post">Link</a>')
    delivery = WebmentionDelivery.find_by!(source_entry_id: article.id)
    delivery.update!(status: 'failed', last_error: 'Delivery returned HTTP 503', next_attempt_at: nil)
    get '/admin/webmention_deliveries'
    expect(last_response).to be_ok
    expect(last_response.body).to include('Delivery returned HTTP 503')
    token = Nokogiri::HTML(last_response.body).at_css('input[name="csrf_token"]')['value']

    post "/admin/webmention_deliveries/#{delivery.id}/retry", { csrf_token: token }
    expect(last_response.status).to eq(303)
    expect(delivery.reload).to have_attributes(status: 'pending', attempts: 0, last_error: nil)
  end

  it 'accepts Webmentions without a CAPTCHA in production mode' do
    allow(Lokka).to receive(:production?).and_return(true)
    post '/webmention', { source: source, target: target }
    expect(last_response.status).to eq(202)

    post '/webmention-other', { source: source, target: target }
    expect(last_response.status).to eq(402)
  end

  it 'rejects a notification to a draft' do
    article.update!(draft: true)
    post '/webmention', { source: source, target: target }
    expect(last_response.status).to eq(400)
    expect(Mention.webmentions).to be_empty
  end
end
