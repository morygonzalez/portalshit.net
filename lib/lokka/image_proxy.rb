# frozen_string_literal: true

require 'base64'
require 'uri'

module Lokka
  module ImageProxy
    BASE_URL = 'https://portalshit.net/imageproxy/'
    SITE_HOSTS = %w[portalshit.net resources.portalshit.net].freeze
    LOGO_PATH = '/theme/portalshit/ogp_image.png'

    def self.avif_url(url)
      url = url.to_s
      proxied = url.start_with?(BASE_URL)
      options, original = proxied ? url.delete_prefix(BASE_URL).split('/', 2) : [nil, url]
      return if original.nil? || original.start_with?(BASE_URL)

      uri = URI.parse(original)
      return unless uri.is_a?(URI::HTTP) && uri.host && !uri.userinfo
      return unless proxied || SITE_HOSTS.include?(uri.host)
      return unless uri.path.match?(/\.jpe?g\z/i) || (proxied && uri.path.match?(/\.png\z/i)) ||
                    (uri.host == 'portalshit.net' && uri.path == LOGO_PATH)

      if proxied
        options = options.split(',')
        return if options.include?('avif')

        options -= %w[jpeg jpg png tiff webp gif bmp]
        "#{BASE_URL}#{[*options, 'avif'].join(',')}/#{original}"
      else
        "#{BASE_URL}avif/#{Base64.urlsafe_encode64(original, padding: false)}"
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
  end
end
