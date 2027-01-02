# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Lokka::Webmention::Outbox do
  let(:target) { 'https://example.com/post?q=a%20b#part' }
  let(:endpoint) { 'https://mentions.example.com/inbox' }
  let(:body) { %(<a href="#{target}">Reference</a><a href="/internal">Internal</a>) }
  let(:sender) { instance_double(Lokka::Webmention::Sender) }

  before do
    allow(Lokka::Webmention::Sender).to receive(:new).and_return(sender)
    allow(sender).to receive(:discover).with(target).and_return(endpoint)
  end

  it 'queues on publication, deduplicates links, and sends updates and removals' do
    article = create(:post, draft: true, body: body * 2)
    expect(WebmentionDelivery.count).to eq(0)
    article.update!(draft: false)
    delivery = WebmentionDelivery.find_by!(source_entry_id: article.id)
    expect(WebmentionDelivery.count).to eq(1)
    expect(delivery).to have_attributes(target_url: target, linked: true, status: 'pending')
    expect(sender).to receive(:send_notification).with(endpoint, source: delivery.source_url, target: target).exactly(3).times

    described_class.deliver_due
    expect(delivery.reload.status).to eq('sent')
    article.update!(body: "<p>Edited</p>#{body}")
    expect(delivery.reload.status).to eq('pending')
    described_class.deliver_due

    article.update!(body: '<p>Removed</p>')
    expect(delivery.reload).to have_attributes(linked: false, status: 'pending')
    described_class.deliver_due
    expect(delivery.reload.status).to eq('sent')
  end

  it 'keeps a removal queued after deleting a source that previously sent a notification' do
    article = create(:post, body: body)
    allow(sender).to receive(:send_notification)
    described_class.deliver_due

    delivery = WebmentionDelivery.find_by!(source_entry_id: article.id)
    article.destroy!
    expect(delivery.reload).to have_attributes(source_entry_id: nil, linked: false, status: 'pending')
  end

  it 'cancels an unsent notification if the link disappears' do
    article = create(:post, body: body)
    delivery = WebmentionDelivery.find_by!(source_entry_id: article.id)
    article.update!(draft: true)
    expect(delivery.reload).to have_attributes(status: 'cancelled', linked: false, next_attempt_at: nil)
  end

  it 'backs off on delivery failure' do
    article = create(:post, body: body)
    allow(sender).to receive(:send_notification).and_raise(Lokka::Webmention::Sender::DeliveryError, 'Delivery returned HTTP 503')
    described_class.deliver_due
    delivery = WebmentionDelivery.find_by!(source_entry_id: article.id)
    expect(delivery).to have_attributes(status: 'failed', attempts: 1, last_error: 'Delivery returned HTTP 503')
    expect(delivery.next_attempt_at).to be > Time.current
  end
end

RSpec.describe Lokka::Webmention::Sender do
  let(:fetcher) { instance_double(Lokka::Webmention::Fetcher) }
  let(:target) { 'https://example.com/old' }
  let(:final_url) { URI('https://example.com/blog/post') }

  it 'prefers the final response Link header over an HTML endpoint' do
    allow(fetcher).to receive(:get).with(target, discovery: true).
      and_return([200, '<link rel="webmention" href="/html">', final_url,
                  ['</next>; rel=next; title="ignore; rel=webmention", <../inbox>; rel="alternate webmention"']])

    expect(described_class.new(fetcher:).discover(target)).to eq('https://example.com/inbox')
  end

  it 'resolves an HTML endpoint against the document base' do
    allow(fetcher).to receive(:get).with(target, discovery: true).
      and_return([200, '<base href="/mentions/"><a rel="webmention" href="inbox">Webmention</a>', final_url, nil])

    expect(described_class.new(fetcher:).discover(target)).to eq('https://example.com/mentions/inbox')
  end
end
