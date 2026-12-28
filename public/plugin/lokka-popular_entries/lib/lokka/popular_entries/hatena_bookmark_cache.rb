# frozen_string_literal: true

require 'active_support'
require 'active_support/core_ext/hash/conversions'
require 'fileutils'
require 'open-uri'
require 'tempfile'

module Lokka
  class HatenaBookmarkCache
    def initialize(root)
      @directory = File.join(root, 'tmp', 'popular_entries')
      @cache_path = File.join(@directory, 'hatena-bookmark.cache')
    end

    def read
      result = Marshal.load(File.binread(@cache_path))
      valid?(result) ? result : {}
    rescue SystemCallError, IOError, ArgumentError, TypeError
      {}
    end

    def refresh!
      FileUtils.mkdir_p(@directory)
      File.open("#{@cache_path}.lock", 'a') do |lock|
        return false unless lock.flock(File::LOCK_EX | File::LOCK_NB)

        result = retrieve_bookmarks
        raise ArgumentError, 'Invalid or empty Hatena bookmark feed' unless valid?(result) && !result.empty?

        Tempfile.create('hatena-bookmark-', @directory) do |file|
          file.binmode
          file.write(Marshal.dump(result))
          file.flush
          file.chmod(0o644)
          File.rename(file.path, @cache_path)
        end
        true
      end
    end

    private

    def valid?(result)
      result.is_a?(Hash) && result.all? do |slug, item|
        slug.is_a?(String) && item.is_a?(Hash) &&
          item[:bookmark_count].is_a?(Integer) && item[:bookmark_url].is_a?(String)
      end
    end

    def retrieve_bookmarks
      ua = 'AppleWebKit/604.5.6 (KHTML, like Gecko) Reeder/3.1.2 Safari/604.5.6'
      url = 'https://b.hatena.ne.jp/site/portalshit.net/?sort=count&mode=rss'
      content = URI.open(url, 'User-Agent' => ua, open_timeout: 5, read_timeout: 5).read
      parsed = Hash.from_xml(content)

      items = parsed.fetch('RDF').fetch('item')
      items = [items] if items.is_a?(Hash)
      raise ArgumentError, 'Empty Hatena bookmark feed' unless items.is_a?(Array) && !items.empty?

      slugs = items.each_with_object({}) do |item, result|
        link = item['link']
        entry_path = link.sub(%r{http://}, '/entry/').sub(%r{https://}, '/entry/s/')
        slug = link.
          gsub(%r{https?://portalshit\.net/(\d{4}/\d{2}/\d{2}/|article\.php\?id=)?}, '')
        bookmark_count = item['bookmarkcount']
        bookmark_url = "https://b.hatena.ne.jp#{entry_path}"
        result[slug] = { bookmark_count: bookmark_count.to_i, bookmark_url: bookmark_url }
      end

      slug_redirects = {
        'thought-on-own-house' => 'thoughts-on-own-house',
        'internet-is-becomming-inconvenient' => 'internet-becomes-inconvenient'
      }
      slug_redirects.each do |old_slug, new_slug|
        old_bookmark = slugs.delete(old_slug)
        next unless old_bookmark

        if slugs[new_slug]
          slugs[new_slug][:bookmark_count] += old_bookmark[:bookmark_count]
        else
          slugs[new_slug] = old_bookmark
        end
      end

      slugs.sort_by {|_, item| item[:bookmark_count] }.reverse.to_h
    end
  end
end
