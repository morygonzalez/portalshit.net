# frozen_string_literal: true

require 'rack/bad_request'

module Lokka
  module Middleware
    # Rejects requests whose query string or form body contains parameter names
    # that are not valid Ruby identifiers. kaminari-sinatra feeds query params
    # to ActionView::Base, which assigns them as instance variables
    # (`instance_variable_set("@#{key}", value)`) and raises NameError for
    # keys like ` AND 1`. Invalid byte sequences can also raise ArgumentError
    # when a later filter applies a UTF-8 regexp. Such keys only appear in
    # probes, so we drop them at the edge with 400.
    class RejectInvalidQueryKeys
      VALID_KEY = /\A[A-Za-z_][A-Za-z0-9_]*\z/
      # Google reCAPTCHA posts this documented field with hyphens. It is not
      # used as a view instance-variable name, so permit only this exact key.
      ALLOWED_FORM_KEYS = ['g-recaptcha-response'].freeze
      STATIC_EXT = /\.(?:css|js|map|png|jpe?g|gif|svg|ico|webp|avif|woff2?|ttf|otf|eot)\z/i

      def initialize(app)
        @app = app
      end

      def call(env)
        request = Rack::Request.new(env)

        return bad_request if invalid_input?(env, request)

        @app.call(env)
      end

      private

      def invalid_input?(env, request)
        invalid_query?(env) || invalid_form?(request)
      rescue Rack::QueryParser::ParamsTooDeepError,
             Rack::QueryParser::ParameterTypeError,
             Rack::QueryParser::InvalidParameterError,
             Rack::BadRequest,
             ArgumentError
        true
      end

      def invalid_query?(env)
        query = env['QUERY_STRING']
        path = env['PATH_INFO']

        query.is_a?(String) && !query.empty? && query.include?('=') &&
          !(path.is_a?(String) && STATIC_EXT.match?(path)) &&
          invalid_keys?(Rack::Utils.parse_query(query))
      end

      def invalid_form?(request)
        params = request.POST
        !params.is_a?(Hash) || params.keys.any? { |key| !valid_form_key?(key) }
      end

      def invalid_keys?(params)
        !params.is_a?(Hash) || params.keys.any? { |key| !valid_key?(key) }
      end

      def valid_key?(key)
        key.is_a?(String) && key.valid_encoding? && key.ascii_only? && VALID_KEY.match?(key)
      end

      def valid_form_key?(key)
        valid_key?(key) || ALLOWED_FORM_KEYS.include?(key)
      end

      def bad_request
        [400, { 'content-type' => 'text/plain' }, ['Bad Request']]
      end
    end
  end
end
