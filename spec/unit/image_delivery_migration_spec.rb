# frozen_string_literal: true

require_relative '../spec_helper'
require_relative '../../lib/lokka/image_delivery_migration'

RSpec.describe Lokka::ImageDeliveryMigration do
  let(:resource) { 'https://resources.portalshit.net/' }
  let(:delivery) { 'https://images.portalshit.net/' }

  it 'rewrites image references without editing the surrounding Markdown or original links' do
    html_url = "#{resource}nested/%E7%94%BB.JPG?a=1&amp;b=2#preview"
    body = <<~MARKDOWN
      日本語

      ![inline](#{resource}inline.jpg "title")
      ![reference][photo]

      [photo]: #{resource}reference.jpeg
      [download](#{resource}inline.jpg)

      `![code](#{resource}inline.jpg)`

      ~~~html
      <img src="#{resource}inline.jpg">
      ~~~

      <img  src='#{html_url}' srcset='/imageproxy/300x,nonsense/uncertain.jpg 1x, /imageproxy/600x,fit/high.jpeg 2x'>
    MARKDOWN
    entry = build(:entry, markup: 'redcarpet', body: body)
    exclusions = Hash.new(0)
    plan = described_class.plan_entry(entry, exclusions: exclusions)

    expect(plan.fetch('before')).to eq(body)
    expect(plan.fetch('after')).to eq(body.
      sub("![inline](#{resource}", "![inline](#{delivery}avif/").
      sub("[photo]: #{resource}", "[photo]: #{delivery}avif/").
      sub("src='#{resource}", "src='#{delivery}avif/").
      sub('/imageproxy/600x,fit/high.jpeg', "#{delivery}600x,fit,avif/high.jpeg"))
    expect(exclusions).to include('unsupported_proxy_options_or_path' => 1, 'outside_supported_image_attribute' => 3)

    entry.body = plan.fetch('after')
    expect(described_class.plan_entry(entry, exclusions: Hash.new(0))).to be_nil
  end

  it 'preserves shared link definitions, typed JPEG sources and unverified formats' do
    entry = build(:entry, markup: 'redcarpet', body: <<~MARKDOWN)
      ![image][shared] and [original][shared]

      [shared]: #{resource}shared.jpg

      <picture>
        <source type="image/jpeg" srcset="#{resource}typed.jpg">
        <source type="image/png" srcset="#{resource}fallback.png">
        <img src="#{resource}regular.png">
      </picture>

      ![animation](#{resource}animated.gif)
      ![typo](https://resources.portlashit.net/typo.jpg)
    MARKDOWN
    exclusions = Hash.new(0)
    plan = described_class.plan_entry(entry, exclusions: exclusions)
    expect(plan.fetch('after')).to eq(entry.raw_body.sub("#{resource}regular.png", "#{delivery}webp/regular.png"))
    expect(exclusions).to eq(
      'outside_supported_image_attribute' => 3,
      'gif_animation_unverified' => 1,
      'unverified_hostname' => 1
    )
  end

  it 'updates the type on old AVIF sources when every candidate becomes WebP' do
    body = <<~HTML
      <picture>
        <source TYPE='image/avif' srcset="/imageproxy/300x,avif/first.PNG 1x, /imageproxy/600x,avif/second.png 2x">
        <img src="/imageproxy/300x/first.PNG">
      </picture>
      <picture>
        <source type="image/avif" srcset="/imageproxy/300x,avif/first.PNG 1x, /imageproxy/600x,avif/second.jpg 2x">
        <img src="#{resource}second.jpg">
      </picture>
    HTML
    entry = build(:entry, markup: 'html', body: body)
    plan = described_class.plan_entry(entry, exclusions: Hash.new(0))

    expect(plan.fetch('after')).to include(
      "<source TYPE='image/webp' srcset=\"#{delivery}300x,webp/first.PNG 1x, #{delivery}600x,webp/second.png 2x\">",
      '<img src="/imageproxy/300x/first.PNG">',
      "<source type=\"image/avif\" srcset=\"/imageproxy/300x,avif/first.PNG 1x, #{delivery}600x,avif/second.jpg 2x\">"
    )
    entry.body = plan.fetch('after')
    expect(described_class.plan_entry(entry, exclusions: Hash.new(0))).to be_nil
  end

  it 'applies and rolls back an unchanged entry without touching timestamps' do
    entry = create(:entry, markup: 'html', body: %(<img src="#{resource}photo.jpg">))
    plan = described_class.plan_entry(entry, exclusions: Hash.new(0))
    updated_at = entry.updated_at

    expect(described_class.update_entry(plan)).to eq('updated')
    expect(described_class.update_entry(plan)).to eq('already_done')
    expect(entry.reload.raw_body).to eq(plan.fetch('after'))
    expect(entry.updated_at).to eq(updated_at)
    expect(described_class.update_entry(plan, rollback: true)).to eq('updated')
    expect(described_class.update_entry(plan, rollback: true)).to eq('already_done')
    expect(entry.reload.raw_body).to eq(plan.fetch('before'))
    expect(entry.updated_at).to eq(updated_at)

    entry.update_columns(body: 'edited')
    expect(described_class.update_entry(plan)).to eq('edited')
    entry.update_columns(body: plan.fetch('after'), updated_at: updated_at + 1.second)
    expect(described_class.update_entry(plan, rollback: true)).to eq('edited')
  end

  it 'round-trips migrated AVIF sources for original image consumers' do
    source = "#{resource}nested/a%20b.JpEg?v=2#part"
    migrated = Lokka::ImageProxy.delivery_url("/imageproxy/400x400,fit/#{source}")
    expect(migrated).to eq("#{delivery}400x400,fit,avif/nested/a%20b.JpEg?v=2#part")
    expect(Lokka::ImageProxy.original_url(migrated)).to eq(source)
    expect(Lokka::ImageProxy.avif_url(migrated)).to be_nil
    expect(Lokka::ImageProxy.url(migrated, '200')).to eq('https://portalshit.net/imageproxy/200/nested/a%20b.JpEg?v=2#part')
  end
end
