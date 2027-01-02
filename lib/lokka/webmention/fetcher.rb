# frozen_string_literal: true

module Lokka
  module Webmention
    class Fetcher
      class Unavailable < StandardError; end

      REDIRECTS = [301, 302, 303, 307, 308].freeze
      BODY_LIMIT = 1.megabyte

      def get(url)
        Timeout.timeout(12) do
          uri = Webmention.parse_url(url)
          4.times do
            code, body, location = request(uri)
            return [code, body, uri] unless REDIRECTS.include?(code)

            raise Unavailable if location.blank?

            uri = Webmention.parse_url(URI.join(uri, location).to_s)
          end
          raise Unavailable
        end
      rescue Timeout::Error, SystemCallError, IOError, SocketError, OpenSSL::SSL::SSLError,
             Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError, URI::Error, InvalidURL, OGP::UrlGuard::UnsafeUrl
        raise Unavailable
      end

      private

      def request(uri)
        address = OGP::UrlGuard.public_addresses!(uri).find(&:ipv4?)
        raise Unavailable unless address

        http = Net::HTTP.new(uri.hostname, uri.port, nil)
        http.ipaddr = address.to_s
        http.use_ssl = uri.scheme == 'https'
        http.open_timeout = 3
        http.read_timeout = 3
        http.write_timeout = 3
        http.max_retries = 0

        http.request_get(uri.request_uri, 'User-Agent' => 'portalshit Webmention', 'Accept-Encoding' => 'identity') do |response|
          code = response.code.to_i
          return [code, nil, response['location']] unless code == 200

          raise Unavailable unless response.content_type == 'text/html'
          raise Unavailable unless [nil, 'identity'].include?(response['content-encoding'])

          body = String.new
          response.read_body do |chunk|
            raise Unavailable if body.bytesize + chunk.bytesize > BODY_LIMIT

            body << chunk
          end
          return [code, body, nil]
        end
      end
    end
  end
end
