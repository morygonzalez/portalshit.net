# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Lokka::InternalMentions do
  %w[html kramdown].each do |markup|
    it "extracts links from #{markup} with invalid UTF-8 in the stored body" do
      target = create(:post, slug: 'linked')
      source = create(:post, markup: markup)
      link = markup == 'html' ? %(<a href="#{target.link}">Linked</a>) : "[Linked](#{target.link})"
      raw_body = "Invalid text: \xFF\n\n#{link}"
      allow(source).to receive(:raw_body).and_return(raw_body)

      described_class.new.replace(source)

      expect(Mention.internal.where(source_entry_id: source.id).pluck(:target_entry_id)).to eq([target.id])
      expect(raw_body).not_to be_valid_encoding
    end
  end

  it 'records only distinct links and removes them when the source becomes a draft' do
    target = create(:post, slug: 'linked')
    unrelated = create(:post, slug: 'linked-extra')
    source = create(:post, body: <<~HTML)
      <a href="#{target.link}#section">Linked</a>
      <a href="https://portalshit.net#{target.link}">Same article</a>
      <a href="https://example.org#{unrelated.link}">External</a>
      <p>#{unrelated.link}</p>
    HTML

    mentions = Mention.internal.where(source_entry_id: source.id)
    expect(mentions.pluck(:target_entry_id)).to eq([target.id])

    source.update!(draft: true)
    expect(mentions).to be_empty
  end
end
