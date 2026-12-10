# frozen_string_literal: true

require_relative 'spec_helper'

describe 'Archives JSON' do
  before do
    create(:site)
    Option.permalink_enabled = 'true'
  end

  it 'projects post metadata and loads categories for the filtered posts' do
    Option.permalink_format = '/%year%/%monthnum%/%postname%'
    category = create(:category)
    older = create(:post, category: category, created_at: Time.utc(2024, 3, 2))
    newest = create(:post, category: category, slug: 'newest', created_at: Time.utc(2024, 3, 5))
    earlier_month = create(:post, category: category, created_at: Time.utc(2024, 2, 10))
    other_year = create(:post, category: category, created_at: Time.utc(2023, 3, 5))
    draft = create(:draft_post, category: category, created_at: Time.utc(2024, 3, 6))
    uncategorized = create(:post, created_at: Time.utc(2024, 3, 7))
    create(:post, category: category, created_at: Time.utc(2024, 3, 8))
    tag = create(:tag)
    create(:tagging, tag: tag, taggable_id: newest.id)
    expect(Search).to receive(:query).with('query', 10_000).
      and_return([older, newest, earlier_month, other_year, draft, uncategorized].map(&:id))

    queries = []
    subscriber = ->(_name, _start, _finish, _id, payload) { queries << payload[:sql] }
    ActiveSupport::Notifications.subscribed(subscriber, 'sql.active_record') do
      get '/archives.json', year: '2024', query: 'query'
    end

    expect(last_response.status).to eq(200)
    months = JSON.parse(last_response.body)
    expect(months.keys).to eq(['2024-03-01 00:00:00', '2024-02-01 00:00:00'])
    march = months.values.first
    expect(march.map { |post| post.fetch('id') }).to eq([newest.id, older.id])
    expect(months.values.last.map { |post| post.fetch('id') }).to eq([earlier_month.id])
    expect(march.first).to eq(
      'id' => newest.id,
      'category' => category.as_json(only: %i[id title slug]),
      'tags' => [tag.as_json],
      'title' => newest.title,
      'link' => '/2024/03/newest',
      'created_at' => newest.reload.created_at.as_json
    )
    expect(march.last.fetch('link')).to eq("/2024/03/#{older.id}")

    selects = queries.grep(/\ASELECT/i).map { |sql| sql.delete('"`') }
    post_query = selects.find { |sql| sql.match?(/INNER JOIN categories\b/i) }
    projection = post_query[/\ASELECT (.+?) FROM /i, 1]
    expect(projection.split(/,\s*/)).to contain_exactly(
      'entries.id', 'entries.category_id', 'entries.title', 'entries.slug', 'entries.created_at'
    )
    category_queries = selects.grep(/\bFROM categories\b/i)
    expect(category_queries.size).to eq(1)
    expect(category_queries.first).not_to match(/GROUP BY/i)
  end

  it 'supports permalink keys that read columns outside the archive projection' do
    Option.permalink_format = '/%raw_body%'
    post = create(:post, category: create(:category), body: 'custom-path')

    get '/archives.json'

    expect(last_response.status).to eq(200)
    expect(JSON.parse(last_response.body).values.flatten.first).to include(
      'id' => post.id, 'link' => '/custom-path'
    )
  end
end
