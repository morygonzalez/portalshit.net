# frozen_string_literal: true

require_relative '../spec_helper'
require_relative '../../lib/lokka/image_delivery_migration'

RSpec.describe Lokka::ImageDeliveryMigration do
  it 'migrates every old proxy URL while retaining direct resource references' do
    body = <<~MARKDOWN
      <picture>
        <source type="image/avif" srcset="/imageproxy/300x,avif/photo.PNG 1x, /imageproxy/600x,avif/photo.PNG 2x">
        <img src="/imageproxy/300x/photo.PNG">
      </picture>

      ![Direct](https://resources.portalshit.net/direct.jpg)

      ![Old](/imageproxy/800x,fit/nested/photo.jpg?version=2#detail)

      `![Example](/imageproxy/100/example.jpg)`
    MARKDOWN
    entry = build(:entry, markup: 'redcarpet', body: body)
    exclusions = Hash.new(0)
    plan = described_class.plan_entry(entry, exclusions: exclusions)
    expected = body.gsub('/imageproxy/', 'https://images.portalshit.net/')

    expect(plan.fetch('after')).to eq(expected)
    expect(exclusions).to be_empty
    entry.body = expected
    expect(described_class.plan_entry(entry, exclusions: Hash.new(0))).to be_nil
  end

  it 'preserves external image URLs and conversion options through the new proxy' do
    original = 'https://portalshit.net/theme/portalshit/ogp_image.png?size=1'
    old_url = "https://portalshit.net/imageproxy/24,avif/#{original}"
    new_url = "https://images.portalshit.net/24,avif/#{original}"

    expect(Lokka::ImageProxy.delivery_url(old_url)).to eq(new_url)
    expect(Lokka::ImageProxy.original_url(new_url)).to eq(original)
    expect(Lokka::ImageProxy.url(original, '350x')).to eq("https://images.portalshit.net/350x/#{original}")
  end

  it 'applies and rolls back the reviewed body without overwriting later edits' do
    entry = create(:entry, markup: 'html', body: '<img src="/imageproxy/350x/photo.jpg">')
    updated_at = entry.updated_at
    plan = described_class.plan_entry(entry, exclusions: Hash.new(0))

    expect(described_class.update_entry(plan)).to eq('updated')
    expect(described_class.update_entry(plan)).to eq('already_done')
    expect(entry.reload.updated_at).to eq(updated_at)
    expect(described_class.update_entry(plan, rollback: true)).to eq('updated')
    expect(entry.reload.raw_body).to eq(plan.fetch('before'))

    entry.update_columns(body: 'edited')
    expect(described_class.update_entry(plan)).to eq('edited')
    expect(entry.reload.raw_body).to eq('edited')
  end
end
