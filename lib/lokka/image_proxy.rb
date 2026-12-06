# frozen_string_literal: true

require 'base64'
require 'uri'

module Lokka
  module ImageProxy
    BASE_URL = 'https://portalshit.net/imageproxy/'
    RESOURCE_BASE_URL = 'https://resources.portalshit.net/'
    PROXY_PREFIX = %r{\A(?:https://portalshit\.net)?/imageproxy/([^/]+)/}
    SITE_HOSTS = %w[portalshit.net resources.portalshit.net].freeze
    LOGO_PATH = '/theme/portalshit/ogp_image.png'

    def self.url(source, options)
      source = original_url(source)
      "#{BASE_URL}#{options}/#{resource_path(source) || source}"
    end

    def self.original_url(url)
      source = url.to_s
      return source unless source.match?(PROXY_PREFIX)

      source = source.sub(PROXY_PREFIX, '') while source.match?(PROXY_PREFIX)
      return source if source.empty? || source.match?(%r{\A(?:[a-z][a-z\d+.-]*:|/)}i)

      "#{RESOURCE_BASE_URL}#{source}"
    end

    def self.avif_url(url)
      url = url.to_s
      proxy = url.match(PROXY_PREFIX)
      original = original_url(url)

      uri = URI.parse(original)
      return unless uri.is_a?(URI::HTTP) && uri.host && !uri.userinfo
      return unless proxy || SITE_HOSTS.include?(uri.host)
      return unless uri.path.match?(/\.jpe?g\z/i) || (proxy && uri.path.match?(/\.png\z/i)) ||
                    (uri.host == 'portalshit.net' && uri.path == LOGO_PATH)

      if proxy
        options = proxy[1].split(',')
        return if options.include?('avif')

        options -= %w[jpeg jpg png tiff webp gif bmp]
        self.url(original, [*options, 'avif'].join(','))
      else
        source = resource_path(original) || Base64.urlsafe_encode64(original, padding: false)
        "#{BASE_URL}avif/#{source}"
      end
    rescue URI::InvalidURIError
      nil
    end

    def self.avif_srcset(srcset)
      return if srcset.strip.empty?

      srcset.split(/,\s+/).map do |candidate|
        parts = candidate.strip.match(/\A(\S+)(?:\s+(\d+w|(?:\d+(?:\.\d+)?|\.\d+)x))?\z/)
        return unless parts

        url = avif_url(parts[1])
        return unless url

        [url, parts[2]].compact.join(' ')
      end.join(', ')
    end

    def self.resource_path(source)
      return unless source.start_with?(RESOURCE_BASE_URL)

      path = source.delete_prefix(RESOURCE_BASE_URL)
      # Keep paths that could be interpreted as a URL scheme or authority absolute.
      path unless path.empty? || path.match?(%r{\A/|\A[^/?#]*(?::|%3a|%2f|%5c)}i)
    end
    private_class_method :resource_path
  end
end
