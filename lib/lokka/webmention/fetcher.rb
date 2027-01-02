# frozen_string_literal: true

module Lokka
  module Webmention
    class Fetcher
      class Unavailable < StandardError; end

      REDIRECTS = [301, 302, 303, 307, 308].freeze
      BODY_LIMIT = 1.megabyte
      REQUEST_HEADERS = { 'User-Agent' => 'portalshit Webmention', 'Accept-Encoding' => 'identity' }.freeze
      CONNECTION_ERRORS = [Timeout::Error, SystemCallError, IOError, SocketError, OpenSSL::SSL::SSLError,
                           Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError, URI::Error, InvalidURL,
                           OGP::UrlGuard::UnsafeUrl].freeze

      def get(url, discovery: false)
        Timeout.timeout(12) do
          uri = Webmention.parse_url(url)
          4.times do
            code, body, location, links = request(uri, discovery:)
            return [code, body, uri, links] unless REDIRECTS.include?(code)

            raise Unavailable if location.blank?

            uri = Webmention.parse_url(URI.join(uri, location).to_s)
          end
          raise Unavailable
        end
      rescue *CONNECTION_ERRORS
        raise Unavailable
      end

      def post(url, fields)
        Timeout.timeout(12) do
          uri = Webmention.parse_url(url)
          headers = REQUEST_HEADERS.merge('Content-Type' => 'application/x-www-form-urlencoded')
          connection(uri).request_post(uri.request_uri, URI.encode_www_form(fields), headers) do |response|
            return response.code.to_i
          end
        end
      rescue *CONNECTION_ERRORS
        raise Unavailable
      end

      private

      def connection(uri)
        address = OGP::UrlGuard.public_addresses!(uri).find(&:ipv4?)
        raise Unavailable unless address

        http = Net::HTTP.new(uri.hostname, uri.port, nil)
        http.ipaddr = address.to_s
        http.use_ssl = uri.scheme == 'https'
        http.open_timeout = 3
        http.read_timeout = 3
        http.write_timeout = 3
        http.max_retries = 0
        http
      end

      def request(uri, discovery:)
        connection(uri).request_get(uri.request_uri, REQUEST_HEADERS) do |response|
          code = response.code.to_i
          links = response.get_fields('link') if discovery
          return [code, nil, response['location'], links] unless code == 200

          return [code, nil, nil, links] if discovery && response.content_type != 'text/html'
          raise Unavailable unless response.content_type == 'text/html'
          raise Unavailable unless [nil, 'identity'].include?(response['content-encoding'])

          body = String.new
          response.read_body do |chunk|
            raise Unavailable if body.bytesize + chunk.bytesize > BODY_LIMIT

            body << chunk
          end
          return [code, body, nil, links]
        end
      end
    end
  end
end
