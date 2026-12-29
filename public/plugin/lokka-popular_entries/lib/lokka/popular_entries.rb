# frozen_string_literal: true
require 'open-uri'
require 'nokogiri'
require 'lokka/generated_cache'
require_relative 'popular_entries/hatena_bookmark_cache'

module Lokka
  module PopularEntries
    def self.registered(app)
      app.get '/popular' do
        @theme_types << :entries
        @page_title = t('popular_entries')
        @page_description = 'よく読まれている記事。'
        @bread_crumbs = [{ name: t('home'), link: '/' },
                         { name: @page_title }]
        @title = %Q(#{@page_title} - #{@site.title})

        today = Post.includes(:category, :tags).popular(target: 'today', limit: 4)
        yesterday = Post.includes(:category, :tags).popular(target: 'yesterday', limit: 4)
        recent = Post.includes(:category, :tags).popular(target: 'all', limit: 4)
        hatena = Post.includes(:category, :tags).hotentry(limit: 4)

        @popular_entries = {
          today: today,
          yesterday: yesterday,
          recent: recent,
          'hatena-bookmark': hatena
        }

        if markdown_requested?
          sections = @popular_entries.map do |key, entries|
            links = entries.map { |entry| [entry.title, entry.link] }
            title = t("popular_entries_#{key}")
            heading = %i[recent hatena-bookmark].include?(key) ? markdown_link(title, "/popular/#{key}") : h(title)
            "<h2>#{heading}</h2>\n#{markdown_link_list(links)}"
          end
          return render_markdown(["<h1>#{h(@page_title)}</h1>", "<p>#{h(@page_description)}</p>", *sections].join("\n"))
        end

        haml :"plugin/lokka-popular_entries/views/index", layout: :"theme/#{@theme.name}/layout"
      end

      app.get '/popular/today' do
        @theme_types << :entries
        @page_title = t('popular_entries_today')
        @page_description = %(今日（#{l(Date.today, format: :long)}）アクセス数が多い記事の一覧です。)
        @bread_crumbs = [{ name: t('home'), link: '/' },
                         { name: t('popular_entries'), link: '/popular' },
                         { name: @page_title }]
        @title = %Q(#{@page_title} - #{@site.title})
        @entries = Post.includes(:category, :tags).popular(target: 'today', limit: 25)
        haml :"plugin/lokka-popular_entries/views/show", layout: :"theme/#{@theme.name}/layout"
      end

      app.get '/popular/yesterday' do
        @theme_types << :entries
        @page_title = t('popular_entries_yesterday')
        @page_description = %(昨日（#{l(Date.yesterday, format: :long)}）アクセス数が多かった記事の一覧です。)
        @bread_crumbs = [{ name: t('home'), link: '/' },
                         { name: t('popular_entries'), link: '/popular' },
                         { name: @page_title }]
        @title = %Q(#{@page_title} - #{@site.title})
        @entries = Post.includes(:category, :tags).popular(target: 'yesterday', limit: 25)
        haml :"plugin/lokka-popular_entries/views/show", layout: :"theme/#{@theme.name}/layout"
      end

      app.get %r{/popular/(\d{4}\-\d{2}\-\d{2})} do |date|
        @theme_types << :entries
        @page_title = t('popular_entries_on', date: l(Date.parse(date), format: :short))
        @page_description = %(#{l(Date.parse(date), format: :long)}にアクセス数が多かった記事の一覧です。)
        @bread_crumbs = [{ name: t('home'), link: '/' },
                         { name: t('popular_entries'), link: '/popular' },
                         { name: @page_title }]
        @title = %Q(#{@page_title} - #{@site.title})
        @entries = Post.includes(:category, :tags).popular(target: date, limit: 25)
        @date = date
        haml :"plugin/lokka-popular_entries/views/show", layout: :"theme/#{@theme.name}/layout"
      end

      app.get '/popular/recent' do
        @theme_types << :entries
        @page_title = t('popular_entries_recent')
        @page_description = '直近 30 日間でアクセス数が多かった記事の一覧です。'
        @bread_crumbs = [{ name: t('home'), link: '/' },
                         { name: t('popular_entries'), link: '/popular' },
                         { name: @page_title }]
        @title = %Q(#{@page_title} - #{@site.title})
        @entries = Post.includes(:category, :tags).popular(target: 'all', limit: 25)
        return render_markdown_ranking(@entries) if markdown_requested?

        haml :"plugin/lokka-popular_entries/views/show", layout: :"theme/#{@theme.name}/layout"
      end

      app.get '/popular/hatena-bookmark' do
        @theme_types << :entries
        @page_title = t('popular_entries_hatena-bookmark')
        @page_description = 'はてなブックマークでブックマーク数が多い記事の一覧です。'
        @bread_crumbs = [{ name: t('home'), link: '/' },
                         { name: t('popular_entries'), link: '/popular' },
                         { name: @page_title }]
        @title = %Q(#{@page_title} - #{@site.title})
        @entries = Post.includes(:category, :tags).hotentry(limit: 25)
        return render_markdown_ranking(@entries) if markdown_requested?

        haml :"plugin/lokka-popular_entries/views/show", layout: :"theme/#{@theme.name}/layout"
      end
    end
  end

  module Helpers
    def cached_popular_articles
      snapshot = GeneratedCache.popular_articles(Lokka.root, I18n.locale).read
      profile_generated_cache(:popular_articles, snapshot)
      snapshot ? snapshot.value : render_popular_articles
    rescue StandardError => error
      logger.error("Popular articles fallback failed: #{error.class}: #{error.message}")
      ''
    end

    def render_popular_articles
      rankings = @homepage_article_rankings ||= {
        recent: Entry.includes(:category).popular(limit: 6),
        hotentry: Entry.includes(:category).hotentry(limit: 6)
      }
      partial :_popular_articles, locals: rankings
    end

    private

    def render_markdown_ranking(entries)
      links = entries.map { |entry| [entry.title, entry.link] }
      render_markdown("<h1>#{h(@page_title)}</h1>\n<p>#{h(@page_description)}</p>\n#{markdown_link_list(links)}")
    end
  end
end

class Entry
  attr_accessor :bookmark_count, :bookmark_url, :pv

  class << self
    def popular(limit: 5, target: 'all')
      case target
      when 'all', 'today', 'yesterday'
        path = File.join(
          Lokka.root,
          "public/log-aggregation/access-ranking-#{target}.txt"
        )
        access_ranking = File.open(path)
        before = if target == 'yesterday'
                   Date.yesterday.end_of_day
                 else
                   Date.today.end_of_day
                 end
      when /\d{4}-\d{2}-\d{2}/
        target_date = Date.parse(target)
        access_ranking = if target_date < Date.new(2022, 6, 13) || target_date > Date.yesterday
                           nil
                         else
                           url = "https://s3.ap-northeast-1.amazonaws.com/backup.portalshit.net/log/access-ranking-#{target}.txt"
                           OpenURI.open_uri(url) rescue nil
                         end
        before = target_date
      else
        access_ranking = nil
      end

      raise Sinatra::NotFound unless access_ranking

      buffer = 2
      slugs = {}
      access_ranking.each do |line|
        pv, path = *line.split(' ')
        next unless Lokka::PermalinkHelper.custom_permalink_parse(path)
        slug = path.split('/')[-1]
        slugs[slug] = pv
        break if slugs.length == limit + buffer
      end
      entries = includes(:category, :tags).
        published.
        where(slug: slugs.keys).
        where('entries.created_at < ?', before)
      entries.map {|entry|
        entry.pv = slugs[entry.slug]
        entry
      }.sort_by {|entry| -entry.pv.to_i }[0...limit]
    end

    def hotentry(limit: 5)
      slugs = Lokka::HatenaBookmarkCache.new(Lokka.root).read
      return [] if slugs.empty?

      entries = includes(:category, :tags).published.where(slug: slugs.keys)
      entries = entries.sort_by {|entry| slugs.keys.index(entry.slug) }
      entries.map do |entry|
        entry.bookmark_count = slugs[entry.slug][:bookmark_count]
        entry.bookmark_url = slugs[entry.slug][:bookmark_url]
        entry
      end
      entries[0...limit]
    end
  end
end
