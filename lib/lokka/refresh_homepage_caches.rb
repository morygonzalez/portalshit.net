# frozen_string_literal: true

require 'time'
require 'lokka/generated_cache'

module Lokka
  class RefreshHomepageCaches
    class Renderer < App
      def popular_articles(theme)
        @theme = theme
        render_popular_articles
      end
    end

    def run
      articles_ok = refresh_articles
      keywords_ok = refresh_keywords
      articles_ok && keywords_ok
    end

    private

    def refresh_articles
      theme = Theme.new(App.theme, '')
      raise "Popular articles template missing for #{theme.name}" unless File.file?(theme.to_path('_popular_articles.haml'))

      I18n.load_path |= Dir["#{theme.i18n_dir}/*.yml"]
      if HatenaBookmarkCache.new(Lokka.root).read.empty?
        raise 'Hatena bookmark ranking is missing or invalid'
      end

      renderer = Renderer.new!
      results = I18n.available_locales.map do |locale|
        refresh("popular_articles[#{locale}]") do
          GeneratedCache.popular_articles(Lokka.root, locale).refresh! do
            I18n.with_locale(locale) { renderer.popular_articles(theme) }
          end
        end
      end
      results.all?
    rescue StandardError => error
      log("popular_articles failed: #{error.class}: #{error.message}")
      false
    end

    def refresh_keywords
      refresh('popular_keywords') do
        index = App.search_index_path
        raise 'Search index is missing' unless File.file?(File.join(index, 'meta.json'))

        File.open(File.join(index, '.rebuild.lock'), 'a') do |lock|
          next false unless lock.flock(File::LOCK_SH | File::LOCK_NB)

          GeneratedCache.popular_keywords(Lokka.root).refresh! { PopularKeywords.keywords }
        end
      end
    end

    def refresh(name)
      refreshed = yield
      log("#{name} #{refreshed ? 'refreshed' : 'skipped (lock held)'}")
      true
    rescue StandardError => error
      log("#{name} failed: #{error.class}: #{error.message}")
      false
    end

    def log(message)
      puts "#{Time.now.iso8601} #{message}"
    end
  end
end
