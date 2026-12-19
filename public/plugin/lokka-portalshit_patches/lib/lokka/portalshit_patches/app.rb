require 'cgi'
require 'digest'

module Lokka
  class App
    configure do
      bg_config_path = File.expand_path('../../../config.yml', __dir__)
      load_bg_images = -> { YAML.load_file(bg_config_path).fetch('header_bg') }
      startup_bg_images = load_bg_images.call unless development?
      set :header_bg_images, -> { startup_bg_images || load_bg_images.call }
      image_url = ->(mode, image) {
        name = CGI.escapeURIComponent(image.fetch('name'))
        "https://resources.portalshit.net/theme-images/header-bg-#{mode}-#{name}.jpg"
      }
      set :header_bg_candidates, -> {
        header_bg_images.to_h do |mode, images|
          candidates = images.map do |image|
            jpeg = image_url.call(mode, image)
            { jpeg: jpeg, avif: ImageProxy.avif_url(jpeg) }
          end
          [mode, candidates]
        end
      }
      set :header_bg_params, -> {
        bg_images = header_bg_images
        dark_image = bg_images['dark'].sample
        light_image = bg_images['light'].sample
        image_urls = { dark: dark_image, light: light_image }.to_h do |mode, image|
          [mode, image_url.call(mode, image)]
        end
        avif_urls = image_urls.transform_values { |url| ImageProxy.avif_url(url) }
        {
          style: image_urls.flat_map { |mode, url|
            ["--header-bg-#{mode}: url(#{url})", "--header-bg-#{mode}-avif: url(#{avif_urls.fetch(mode)})"]
          }.join('; '),
          'data-bg-dark-url': avif_urls.fetch(:dark),
          'data-bg-light-url': avif_urls.fetch(:light),
          'data-bg-dark-image': "dark-#{dark_image['name']}",
          'data-bg-dark-description': dark_image['description'],
          'data-bg-dark-coord': dark_image['coord'],
          'data-bg-dark-apple-map-url': "https://maps.apple.com/?ll=#{dark_image['coord']}&q=#{CGI.escape(dark_image['description'])}",
          'data-bg-light-image': "light-#{light_image['name']}",
          'data-bg-light-description': light_image['description'],
          'data-bg-light-coord': light_image['coord'],
          'data-bg-light-apple-map-url': "https://maps.apple.com/?ll=#{light_image['coord']}&q=#{CGI.escape(light_image['description'])}"
        }
      }

      # インデックス本体は Search.index が持つ。ここで set :search_index に
      # proc を渡すと、Sinatra は proc をゲッターの本体そのものにするため
      # 参照するたびに Tantiny::Index を開き直すことになる。
      set :search_index_path , File.join(Lokka.root, 'tmp', 'index')
    end

    set :asset_version,
      begin
        revision_time_file = File.join(Lokka.root, 'REVISION_TIME')
        if File.exist?(revision_time_file)
          File.read(revision_time_file).strip
        end
      end

    after '/' do
      cache_control :public, max_age: 5.minutes
    end

    get '/index.atom' do
      @posts = Post.preload(:category, :user).
        published.
        page(params[:page] || 1).
        per(20).
        order(@site.default_order)
      @posts = apply_continue_reading(@posts)

      content_type 'application/atom+xml', charset: 'utf-8'
      feed = builder :'plugin/lokka-portalshit_patches/public/lokka/index'
      if !logged_in? && request.cookies.empty? && request.env['HTTP_AUTHORIZATION'].to_s.empty? &&
         request.query_string.empty?
        cache_control :public, max_age: 0, s_maxage: 3600
      else
        cache_control :private, :no_store
      end
      etag Digest::SHA256.hexdigest(feed), :weak
      feed
    end

    get '/sitemap.xml' do
      @categories = Category.joins(:entries).where(entries: { draft: false }).distinct
      content_type 'application/xml', charset: 'utf-8'
      builder :'plugin/lokka-portalshit_patches/public/lokka/sitemap'
    end

    get '/sitemap/pages.xml' do
      content_type 'application/xml', charset: 'utf-8'
      builder :'plugin/lokka-portalshit_patches/public/lokka/pages/sitemap'
    end

    get '/sitemap/categories/:slug' do
      category = Category.get_by_fuzzy_slug(params[:slug]) || halt(404)
      @posts = category.entries.published.
        includes(:category, :tags, :user).
        order(@site.default_order)
      @posts = apply_continue_reading(@posts)
      content_type 'application/xml', charset: 'utf-8'
      builder :'plugin/lokka-portalshit_patches/public/lokka/categories/sitemap'
    end

    get '/search.json' do
      return if params[:query].blank?
      search_result = Search.query(params[:query])
      posts = Post.published.joins(:category).where(id: search_result).
        sort_by {|post| search_result.index(post.id.to_s) }
      posts_hash = posts.each_with_object([]) {|post, result|
        result << {
          id: post.id,
          title: post.title,
          link: post.link,
          created_at: post.created_at
        }
      }
      cache_control :public, :must_revalidate, max_age: 5.minutes
      content_type :json
      posts_hash.to_json
    end

    get '/categories' do
      @theme_types << :entries

      categories = sorted_categories
      @latest_posts = latest_posts_by_category(categories)
      @category_cards = categories.select { |category| @latest_posts.key?(category.id) }.
        sort_by { |category| [@latest_posts[category.id].created_at, @latest_posts[category.id].id] }.reverse
      @entry_lengths = published_post_counts_by_category

      @title = %Q(#{t('categories')} - #{@site.title})

      @bread_crumbs = [{ name: t('home'), link: '/' },
                       { name: t('categories') }]

      render_detect :categories
    end
  end
end
