# frozen_string_literal: true

require 'strscan'
require 'uri'

module Lokka
  module ImageProxy
    BASE_URL = 'https://portalshit.net/imageproxy/'
    DELIVERY_BASE_URL = 'https://images.portalshit.net/'
    DELIVERY_FORMATS = %w[avif webp].freeze
    RESOURCE_BASE_URL = 'https://resources.portalshit.net/'
    PROXY_PREFIX = %r{\A(?:(?:https?:)?//portalshit\.net)?/imageproxy/([^/]+)/}i

    def self.url(source, options)
      source = original_url(source)
      path = resource_path(source) || source
      "#{DELIVERY_BASE_URL}#{options}/#{path}"
    end

    def self.original_url(url)
      source = url.to_s
      proxied = false
      while source.match?(PROXY_PREFIX)
        source = source.sub(PROXY_PREFIX, '')
        proxied = true
      end

      delivery = delivery_parts(source)
      if delivery
        source = delivery.last
        proxied = true
      end
      return source unless proxied
      return source if source.empty? || source.match?(%r{\A(?:[a-z][a-z\d+.-]*:|/)}i)

      "#{RESOURCE_BASE_URL}#{source}"
    end

    def self.compatible_url(source)
      delivery = delivery_parts(source)
      return source unless delivery

      options, = delivery
      options.empty? ? original_url(source) : source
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

      return source.sub(%r{\A(?:(?:https?:)?//portalshit\.net)?/imageproxy/}i, DELIVERY_BASE_URL) if source.match?(PROXY_PREFIX)

      uri = URI.parse(source)
      return unless uri.host&.casecmp?('resources.portalshit.net')
      format = case File.extname(uri.path).downcase
               when '.jpg', '.jpeg' then 'avif'
               when '.png' then 'webp'
               end
      return unless format

      path = resource_path(source)
      "#{DELIVERY_BASE_URL}#{format}/#{path}" if path
    rescue URI::InvalidURIError
      nil
    end

    def self.avif_url(url)
      delivery = delivery_url(url)
      delivery if delivery_format(delivery) == 'avif'
    end

    def self.delivery_format(url)
      return unless url&.start_with?(DELIVERY_BASE_URL)

      options = url.delete_prefix(DELIVERY_BASE_URL).split('/', 2).first.to_s.split(',')
      options.find { |option| DELIVERY_FORMATS.include?(option) }
    end

    def self.optimized_source(url)
      source = url.to_s
      format = delivery_format(source)
      return ["image/#{format}", source] if format

      delivery = delivery_parts(source)
      if delivery
        options, = delivery
        original = original_url(source)
        extension = File.extname(URI.parse(original).path).downcase
        format = case extension
                 when '.jpg', '.jpeg' then 'avif'
                 when '.png' then original.start_with?(RESOURCE_BASE_URL) ? 'webp' : 'avif'
                 end
        return ["image/#{format}", self.url(original, [*options, format].join(','))] if format
      else
        optimized = delivery_url(source)
        format = delivery_format(optimized)
        return ["image/#{format}", optimized] if format
      end
      nil
    rescue URI::InvalidURIError
      nil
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
      return unless path && !path.empty?

      options = options.split(',', -1)
      resize_options = options - DELIVERY_FORMATS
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
