require_relative 'spec_helper'

describe '/admin/photo_gallery/render' do
  include_context 'admin login'

  let(:images) do
    [
      { filename: 'Album 10.jpg', s3_filename: '10.jpg', url: 'https://example.test/10.jpg', taken_at: '2020:01:01 10:00:00' },
      { filename: 'Album 2.jpg', s3_filename: '2.jpg', url: 'https://example.test/2.jpg', taken_at: '2022-01-01' },
      { filename: 'Album 1.jpg', s3_filename: '1.jpg', url: 'https://example.test/1.jpg', taken_at: '2021-01-01' }
    ]
  end

  it 'defaults to numbered filename order' do
    post '/admin/photo_gallery/render', images: images.to_json
    expect(last_response).to be_successful
    expect(JSON.parse(last_response.body)['body'].scan(%r{href="https://example\.test/([0-9]+)\.jpg"}).flatten).
      to eq(%w[1 2 10])
  end

  it 'accepts capture time order while preserving the selected cover' do
    post '/admin/photo_gallery/render', images: images.to_json, sort_by: 'taken_at', cover_id: '2.jpg'
    expect(last_response).to be_successful
    expect(JSON.parse(last_response.body)['body'].scan(%r{href="https://example\.test/([0-9]+)\.jpg"}).flatten).
      to eq(%w[2 10 1])
  end

  it 'inserts original cover and PhotoSwipe URLs and keeps the resized thumbnail' do
    images[0][:url] = 'https://images.portalshit.net/1280x,avif/10.jpg?version=2'
    images[1][:url] = 'https://images.portalshit.net/avif/2.jpg'

    post '/admin/photo_gallery/render', images: images.to_json, cover_id: '10.jpg'

    expect(last_response).to be_successful
    gallery = Nokogiri::HTML.fragment(JSON.parse(last_response.body)['body'])
    cover = gallery.at_css('.pswp-gallery__item.cover a')
    original = 'https://resources.portalshit.net/10.jpg?version=2'
    expect(cover['href']).to eq(original)
    expect(cover.at_css('img')['src']).to eq(original)
    expect(cover.at_css('source')).to be_nil

    thumbnail = gallery.css('.pswp-gallery__item:not(.cover) a').find do |anchor|
      anchor['href'] == 'https://resources.portalshit.net/2.jpg'
    end
    expect(thumbnail.at_css('source')['srcset']).to eq('https://images.portalshit.net/259x388,avif/2.jpg')
    expect(thumbnail.at_css('img')['src']).to eq('https://portalshit.net/imageproxy/259x388/2.jpg')
  end

  it 'renders the EXIF description in the PhotoSwipe caption' do
    images.first[:description] = "夕景 <script>\n港の風景"

    post '/admin/photo_gallery/render', images: images.to_json

    expect(last_response).to be_successful
    body = JSON.parse(last_response.body)['body']
    expect(body).to include('<li class="description">夕景 &lt;script&gt;<br>港の風景</li>')
  end

  it 'omits the description element when no description is present' do
    post '/admin/photo_gallery/render', images: images.to_json

    expect(last_response).to be_successful
    expect(JSON.parse(last_response.body)['body']).not_to include('class="description"')
  end

  it 'returns an actionable error for an unsupported order' do
    post '/admin/photo_gallery/render', images: images.to_json, sort_by: 'unknown'
    expect(last_response.status).to eq(400)
    expect(JSON.parse(last_response.body)['message']).to include('filename', 'taken_at')
  end
end
