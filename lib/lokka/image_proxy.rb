# frozen_string_literal: true

require 'base64'
require 'strscan'
require 'uri'

module Lokka
  module ImageProxy
    BASE_URL = 'https://portalshit.net/imageproxy/'
    DELIVERY_BASE_URL = 'https://images.portalshit.net/'
    DELIVERY_FORMATS = %w[avif webp].freeze
    DELIVERY_OPTION = /\A(?:[1-9]\d*(?:x[1-9]\d*|x)?|x[1-9]\d*|fit)\z/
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
      delivery = delivery_parts(source)
      return "#{RESOURCE_BASE_URL}#{delivery.last}" if delivery

      return source unless source.match?(PROXY_PREFIX)

      source = source.sub(PROXY_PREFIX, '') while source.match?(PROXY_PREFIX)
      return source if source.empty? || source.match?(%r{\A(?:[a-z][a-z\d+.-]*:|/)}i)

      "#{RESOURCE_BASE_URL}#{source}"
    end

    def self.compatible_url(source)
      delivery = delivery_parts(source)
      return source unless delivery

      options, path = delivery
      original = "#{RESOURCE_BASE_URL}#{path}"
      options.empty? ? original : url(original, options.join(','))
    end

    # srcset URLs can contain commas (for example proxy options or data URLs).
    # A trailing comma ends a candidate. Otherwise its descriptors end at the next comma.
    def self.rewrite_srcset(srcset)
      scanner = StringScanner.new(srcset)
      output = +''
      until scanner.eos?
        output << scanner.scan(/[\t\n\f\r ,]*/).to_s
        break if scanner.eos?

        raw_url = scanner.scan(/[^\t\n\f\r ]+/)
        image_url = raw_url.sub(/,+\z/, '')
        output << (yield image_url) << raw_url.delete_prefix(image_url)
        next if raw_url.end_with?(',')

        output << scanner.scan(/(?:[^,(]|\([^)]*(?:\)|\z))*(?:,|\z)/).to_s
      end
      output
    end

    def self.delivery_url(url)
      source = url.to_s
      return if source.start_with?(DELIVERY_BASE_URL)

      proxy = source.match(PROXY_PREFIX)
      options = proxy ? proxy[1].split(',', -1) : []
      resize_options = options - DELIVERY_FORMATS
      return unless resize_options.all? { |option| option.match?(DELIVERY_OPTION) }

      original = original_url(source)
      uri = URI.parse(original)
      return unless uri.is_a?(URI::HTTP) && uri.host&.casecmp?('resources.portalshit.net')
      return if uri.userinfo || uri.port != uri.default_port
      format = case File.extname(uri.path).downcase
               when '.jpg', '.jpeg' then 'avif'
               when '.png' then 'webp'
               end
      return unless format
      return if format == 'avif' && options.include?('webp')
      return if uri.path.match?(%r{/(?:\.|%2e){1,2}(?:/|\z)}i)

      path = resource_path("#{RESOURCE_BASE_URL}#{original.split('/', 4).fetch(3)}")
      return unless path

      "#{DELIVERY_BASE_URL}#{[*resize_options, format].join(',')}/#{path}"
    rescue URI::InvalidURIError
      nil
    end

    def self.avif_url(url)
      url = url.to_s
      return if url.start_with?(DELIVERY_BASE_URL)

      delivery = delivery_url(url)
      return delivery if delivery_format(delivery) == 'avif'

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

    def self.delivery_format(url)
      return unless url&.start_with?(DELIVERY_BASE_URL)

      url.delete_prefix(DELIVERY_BASE_URL).split('/', 2).first&.split(',')&.last
    end

    def self.optimized_source(url)
      delivery = delivery_url(url)
      return ["image/#{delivery_format(delivery)}", delivery] if delivery

      avif = avif_url(url)
      ['image/avif', avif] if avif
    end

    def self.optimized_srcset(srcset)
      mime_type = nil
      rewritten = rewrite_srcset(srcset) do |url|
        type, optimized_url = optimized_source(url)
        return unless type && (mime_type.nil? || type == mime_type)

        mime_type = type
        optimized_url
      end
      [mime_type, rewritten] if mime_type
    end

    def self.delivery_parts(source)
      return unless source.start_with?(DELIVERY_BASE_URL)

      options, path = source.delete_prefix(DELIVERY_BASE_URL).split('/', 2)
      return unless path && resource_path("#{RESOURCE_BASE_URL}#{path}")

      options = options.split(',', -1)
      resize_options = options - DELIVERY_FORMATS
      return unless (options & DELIVERY_FORMATS).one? && resize_options.all? { |option| option.match?(DELIVERY_OPTION) }

      [resize_options, path]
    end
    private_class_method :delivery_parts

    def self.resource_path(source)
      return unless source.start_with?(RESOURCE_BASE_URL)

      path = source.delete_prefix(RESOURCE_BASE_URL)
      # Keep paths that could be interpreted as a URL scheme or authority absolute.
      path unless path.empty? || path.match?(%r{\A/|\A[^/?#]*(?::|%3a|%2f|%5c)}i)
    end
    private_class_method :resource_path
  end
end
