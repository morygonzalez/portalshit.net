# frozen_string_literal: true

module Lokka
  module Webmention
    class Sender
      class DeliveryError < StandardError; end

      def initialize(fetcher: Fetcher.new)
        @fetcher = fetcher
      end

      def discover(target)
        code, html, url, headers = @fetcher.get(target, discovery: true)
        return if [404, 410].include?(code)
        raise DeliveryError, "Discovery returned HTTP #{code}" unless code.between?(200, 299)

        header_endpoint = from_headers(headers, url)
        return header_endpoint if header_endpoint
        return unless html

        doc = Nokogiri::HTML(html)
        base = Webmention.document_base(doc, url)
        doc.css('link[href], a[href]').each do |link|
          next unless link['rel'].to_s.split.any? { |rel| rel.casecmp?('webmention') }

          endpoint = resolve_endpoint(base, link['href'])
          return endpoint if endpoint
        end
        nil
      end

      def send_notification(endpoint, source:, target:)
        code = @fetcher.post(endpoint, source: source, target: target)
        raise DeliveryError, "Delivery returned HTTP #{code}" unless code.between?(200, 299)
      end

      private

      def from_headers(headers, base)
        Array(headers).each do |header|
          header.scan(/<([^>]*)>((?:[^,<>"]|"(?:\\.|[^"\\])*")*)/) do |href, parameters|
            relation = parameters.scan(/;\s*([^\s=;,]+)\s*=\s*(?:"((?:\\.|[^"\\])*)"|([^\s;,]+))/).
                       find { |name, _, _| name.casecmp?('rel') }
            next unless relation && (relation[1] || relation[2]).split.any? { |rel| rel.casecmp?('webmention') }

            endpoint = resolve_endpoint(base, href)
            return endpoint if endpoint
          end
        end
        nil
      end

      def resolve_endpoint(base, href)
        return if href.blank?

        Webmention.parse_url(URI.join(base, href.strip).to_s).to_s
      rescue URI::Error, InvalidURL
        nil
      end
    end
  end
end
