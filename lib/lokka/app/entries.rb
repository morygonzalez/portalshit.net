# frozen_string_literal: true

module Lokka
  class App
    helpers do
      def page_profile
        request.env['lokka.homepage_profile'] || Middleware::PageProfile.current
      end

      def profile_page(type, path = nil)
        profile = Middleware::PageProfile.current
        return unless profile

        profile.page_type = type
        profile.path = path&.split(/[?#]/, 2)&.first
      end

      def profile_cache(name, state)
        page_profile&.cache(name, state)
      end

      def page_profile_measure(name, &block)
        profile = page_profile
        profile ? profile.measure(name, &block) : block.call
      end

      def profile_generated_cache(name, snapshot)
        profile = page_profile
        return unless profile

        profile.cache(name, snapshot ? 'hit' : 'miss')
        profile.cache(:"#{name}_stale", snapshot.stale?(3600)) if snapshot
      end
    end

    get '/' do
      @theme_types << :index
      @theme_types << :entries

      @posts = Post.published.
                 includes(:category, :tags, :user, :public_comments).
                 page(params[:page] || 1).
                 per(@site.per_page).
                 order(@site.default_order)
      @posts = page_profile_measure(:load_posts) { apply_continue_reading(@posts) }

      @on_this_day_post = page_profile_measure(:on_this_day_query) { OnThisDayPost.new.find }

      @title = @site.title

      @bread_crumbs = [{ name: t('home'), link: '/' }]

      if markdown_requested?
        return page_profile_measure(:render_total) do
          render_markdown_entries(@posts, links: [
            [t('archives.title'), '/archives'],
            [t('popular_entries'), '/popular']
          ])
        end
      end

      page_profile_measure(:render_total) { render_detect :index, :entries }
    end

    get '/index.atom' do
      @posts = Post.published.
                 includes(:category, :tags, :user).
                 page(params[:page] || 1).
                 per(@site.per_page).
                 order(@site.default_order)
      @posts = apply_continue_reading(@posts)

      content_type 'application/atom+xml', charset: 'utf-8'
      builder :'lokka/index'
    end

    get '/search/' do
      @theme_types << :search
      @theme_types << :entries

      @query = params[:query]
      @posts = Post.published.
                 includes(:category, :tags, :user, :public_comments).
                 search(@query).
                 page(params[:page || 1]).
                 per(@site.per_page).
                 order(@site.default_order)
      @posts = apply_continue_reading(@posts)

      @title = "Search by #{h(@query)}"
      @robots = 'noindex'

      @bread_crumbs = [{ name: t('home'), link: '/' },
                       { name: @query }]

      render_detect :search, :entries
    end

    get '/category/:slug' do
      @theme_types << :category
      @theme_types << :entries

      profile_page(:category)
      @category = page_profile_measure(:category_lookup) { Category.get_by_fuzzy_slug(params[:slug]) } || halt(404)
      profile_page(:category, @category.link) if Middleware::PageProfile.current
      @posts = @category.entries.published.
                 includes(:category, :tags, :user).
                 page(params[:page] || 1).
                 per(@site.per_page).
                 order(@site.default_order)
      @posts = page_profile_measure(:load_posts) do
        @posts.load if Middleware::PageProfile.current
        page_profile_measure(:prepare_excerpts) { apply_continue_reading(@posts) }
      end

      @title = @category.title

      @bread_crumbs = [{ name: t('home'), link: '/' }]

      @bread_crumbs << { name: @category.title, link: @category.link }

      return page_profile_measure(:render_total) { render_markdown_entries(@posts) } if markdown_requested?

      page_profile_measure(:render_total) { render_detect :category, :entries }
    end

    get '/tags/:name' do
      @theme_types << :tag
      @theme_types << :entries

      profile_page(:tag)
      @tag = page_profile_measure(:tag_lookup) { Tag.where(name: params[:name]).first } || halt(404)
      profile_page(:tag, @tag.link) if Middleware::PageProfile.current
      @posts = @tag.entries.published.
                 includes(:category, :tags, :user).
                 page(params[:page]).
                 per(@site.per_page).
                 order(@site.default_order)
      @posts = page_profile_measure(:load_posts) do
        @posts.load if Middleware::PageProfile.current
        page_profile_measure(:prepare_excerpts) { apply_continue_reading(@posts) }
      end

      @title = @tag.name

      @bread_crumbs = [{ name: t('home'), link: '/' },
                       { name: @tag.name, link: @tag.link }]

      return page_profile_measure(:render_total) { render_markdown_entries(@posts) } if markdown_requested?

      page_profile_measure(:render_total) { render_detect :tag, :entries }
    end

    get %r{/([\d]{4})/([\d]{2})/} do |year, month|
      @theme_types << :monthly
      @theme_types << :entries

      year = year.to_i
      month = month.to_i
      @posts = Post.published.
                 includes(:category, :tags, :user).
                 between_a_month(DateTime.new(year, month)).
                 page(params[:page]).
                 per(@site.per_page).
                 order(@site.default_order)
      @posts = apply_continue_reading(@posts)

      @title = "#{year}/#{month}"

      @bread_crumbs = [{ name: t('home'), link: '/' },
                       { name: year.to_s, link: "/#{year}/" },
                       { name: "#{year}/#{month}", link: "/#{year}/#{month}/" }]

      return render_markdown_entries(@posts) if markdown_requested?

      render_detect :monthly, :entries
    end

    get %r{/([\d]{4})/} do |year|
      @theme_types << :yearly
      @theme_types << :entries

      year = year.to_i
      @posts = Post.published.
                 includes(:category, :tags, :user).
                 between_a_year(DateTime.new(year)).
                 page(params[:page]).
                 per(@site.per_page).
                 order(@site.default_order)
      @posts = apply_continue_reading(@posts)

      @title = year

      @bread_crumbs = [{ name: t('home'), link: '/' },
                       { name: year.to_s, link: "/#{year}/" }]

      return render_markdown_entries(@posts) if markdown_requested?

      render_detect :yearly, :entries
    end

    get %r{/([_/0-9a-zA-Z-]+)} do |id_or_slug|
      profile_page(:entry)
      @entry = page_profile_measure(:entry_lookup) { Entry.get_by_fuzzy_slug(id_or_slug) } || halt(404)

      redirect to(@entry.link) if @entry.type == 'Post' && custom_permalink?

      @comment = Comment.new

      page_profile_measure(:render_total) { setup_and_render_entry }
    end

    # comment
    post %r{/([_/0-9a-zA-Z-]+)} do |id_or_slug|
      @theme_types << :entry

      @entry = Entry.get_by_fuzzy_slug(id_or_slug) || (custom_permalink? && custom_permalink_entry('/' + id_or_slug))
      return 404 if !@entry || @entry.blank?
      return 404 if params[:check] != 'check'

      @comment = @entry.comments.build(params['comment'])

      @comment[:status] = if params['comment']['status']
                            params['comment']['status']
                          else # unless status value is overridden by plugins
                            logged_in? ? Comment::APPROVED : Comment::MODERATED
                          end
      if @comment.save
        notifier = Lokka::CommentNotifier.new(@comment)
        begin
          notifier.notify_sender_receipt
        rescue => e
          logger.error "Failed to send comment receipt: #{e.class}"
        end
        if @comment.private?
          begin
            notifier.notify_author
          rescue => e
            logger.error "Failed to send private comment notification: #{e.class}"
          end
        end
        session[:comment_submission] = {
          'entry_id' => @entry.id,
          'message' => @comment.private? ? 'theme.comment.private.thanks' : 'theme.comment.thanks'
        }
        redirect to("#{@entry.link}#comments-section")
      else
        setup_and_render_entry
      end
    end

    get '/sitemap.xml' do
      @posts = Post.published.
                 includes(:category, :tags, :user).
                 page(params[:page]).
                 per(@site.per_page).
                 order(@site.default_order)
      @posts = apply_continue_reading(@posts)
      content_type 'application/xml', charset: 'utf-8'
      builder :"lokka/sitemap"
    end
  end
end
