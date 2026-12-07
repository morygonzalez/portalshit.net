# frozen_string_literal: true

require_relative 'spec_helper'

describe 'Optimized images in the portalshit theme' do
  let(:image_path) { 'theme-images/header-bg-dark-heimin.jpg' }
  let(:image) { "https://resources.portalshit.net/#{image_path}" }
  let(:proxy) { 'https://portalshit.net/imageproxy/' }
  let(:delivery) { 'https://images.portalshit.net/' }

  before { create(:site, theme: 'portalshit') }

  it 'preloads the selected header format and pairs responsive AVIF sources with their fallbacks' do
    allow(Entry).to receive(:popular).and_return([])
    allow(Entry).to receive(:hotentry).and_return([])
    create(:post, body: %(<img src="#{image}">))

    get '/', {}, 'HTTP_COOKIE' => 'prefers-color-scheme=dark-mode'

    expect(last_response.status).to eq(200)
    page = Nokogiri::HTML(last_response.body)
    header = page.at_css('header[data-bg-dark-url]')
    preload = page.at_css('link[rel=preload][as=image]')
    expect(preload['type']).to eq('image/avif')
    expect(preload['href']).to start_with("#{delivery}avif/theme-images/header-bg-dark-")
    expect(preload['href']).to eq(header['data-bg-dark-url'])
    expect(header['style']).to include("url(#{preload['href']})")

    picture = page.at_css('.new-entry picture')
    sources = picture.css('source')
    expect(sources.first['media']).to eq(sources[1]['media'])
    expect(sources.first['srcset']).to include("#{delivery}400x400,fit,avif/#{image_path} 1x")
    expect(sources[1]['srcset']).to include("400x400,fit/#{image_path} 1x")
    expect(picture.at_css('img')['src']).to eq("#{proxy}1000x1000,fit/#{image_path}")
  end

  it 'uses AVIF for generated site cards and preserves saved article images and share metadata' do
    linked = create(:post, slug: 'linked-image', body: %(<img src="#{proxy}1280x/#{image_path}">))
    thumbnail = "#{proxy}259x388/#{image}"
    animation = 'https://resources.portalshit.net/animated.gif'
    post = create(:post, slug: 'gallery-entry', body: <<~HTML)
      <div class="photo-gallery"><div class="pswp-gallery__item">
        <a href="#{image}"><img src="#{thumbnail}" alt="Gallery photo"></a>
      </div></div>
      <figure><img src="#{image}" alt="Article photo"></figure>
      <figure><img src="#{animation}"></figure>
      <p><a href="#{linked.link}">Linked article</a></p>
    HTML

    get post.link

    expect(last_response.status).to eq(200)
    page = Nokogiri::HTML(last_response.body)
    gallery = page.at_css('.photo-gallery a')
    expect(gallery['href']).to eq(image)
    expect(gallery.at_css('picture')).to be_nil
    expect(gallery.at_css('img')['src']).to eq(thumbnail)
    expect(page.at_css('figure > img[alt="Article photo"]')['src']).to eq(image)
    expect(page.at_css("img[src='#{animation}']").parent.name).to eq('figure')
    expect(page.at_css('.ogp-image picture source')['srcset']).to eq("#{delivery}200,avif/#{image_path}")
    expect(page.at_css('meta[property="og:image"]')['content']).to eq(image)
    expect(post.reload.raw_body).to include(thumbnail)
  end

  it 'uses migrated image URLs on the site and compatible ones in share metadata and the feed' do
    migrated = "#{delivery}1280x,avif/#{image_path}"
    post = create(:post, body: %(<img src="#{migrated}" srcset="#{migrated} 1x">))

    get post.link

    page = Nokogiri::HTML(last_response.body)
    expect(page.at_css('figure img')['src']).to eq(migrated)
    expect(page.at_css('meta[property="og:image"]')['content']).to eq(image)

    get '/index.atom'

    feed = Nokogiri::XML(last_response.body).remove_namespaces!
    enclosure = feed.at_css('entry link[rel="enclosure"]')
    expect(enclosure['href']).to eq(image)
    expect(enclosure['type']).to eq('image/jpeg')
    image_tag = Nokogiri::HTML.fragment(feed.at_css('entry content').text).at_css('img')
    expect(image_tag['src']).to eq("#{proxy}1280x/#{image_path}")
    expect(image_tag['srcset']).to eq("#{proxy}1280x/#{image_path} 1x")
  end

  it 'uses WebP for PNG cards, gallery sources and visible article images' do
    original = 'https://resources.portalshit.net/gallery.PNG'
    gallery = Lokka::PhotoGallery::Renderer.new([{ s3_filename: 'gallery.PNG', url: original }]).render
    migrated = "#{delivery}1280x,webp/gallery.PNG"
    post = create(:post, body: gallery + %(<img src="#{migrated}">))

    get post.link

    page = Nokogiri::HTML(last_response.body)
    expect(page.at_css('.pswp-gallery__item a')['href']).to eq(original)
    expect(page.at_css('.pswp-gallery__item source')['type']).to eq('image/webp')
    expect(page.at_css('.pswp-gallery__item source')['srcset']).to eq("#{delivery}259x388,webp/gallery.PNG")
    expect(page.at_css('.pswp-gallery__item img')['src']).to eq("#{proxy}259x388/gallery.PNG")
    expect(page.at_css('figure img')['src']).to eq(migrated)
    expect(page.at_css('meta[property="og:image"]')['content']).to eq(original)

    allow(Entry).to receive(:popular).and_return([])
    allow(Entry).to receive(:hotentry).and_return([])
    get '/'
    source = Nokogiri::HTML(last_response.body).at_css('.new-entry picture source')
    expect(source['type']).to eq('image/webp')
    expect(source['srcset']).to include("#{delivery}400x400,fit,webp/gallery.PNG 1x")

    get '/index.atom'
    article = Nokogiri::XML(last_response.body).remove_namespaces!.at_css('entry')
    expect(article.at_css('link[rel="enclosure"]')['type']).to eq('image/png')
    expect(article.at_css('link[rel="enclosure"]')['href']).to eq(original)
    feed_images = Nokogiri::HTML.fragment(article.at_css('content').text).css('img')
    expect(feed_images.map { |image| image['src'] }).to include("#{proxy}1280x/gallery.PNG")
  end

  it 'includes AVIF when generating a gallery and still extracts its cover image' do
    gallery = Lokka::PhotoGallery::Renderer.new([{ s3_filename: 'photo.jpg', url: image }]).render
    post = create(:post, body: gallery)

    document = Nokogiri::HTML.fragment(gallery)
    expect(document.at_css('.pswp-gallery__item a')['href']).to eq(image)
    expect(document.at_css('picture source')['srcset']).to eq("#{delivery}259x388,avif/#{image_path}")
    expect(document.at_css('picture img')['src']).to eq("#{proxy}259x388/#{image_path}")
    expect(post.cover_image).to eq(image)
  end
end
