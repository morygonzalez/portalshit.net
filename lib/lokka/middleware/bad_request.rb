# frozen_string_literal: true

require 'rack/bad_request'

module Lokka
  module Middleware
    class BadRequest
      def initialize(app)
        @app = app
      end

      def call(env)
        @app.call(env)
      rescue Rack::BadRequest
        body = env['REQUEST_METHOD'] == 'HEAD' ? [] : ['Bad Request']
        [400, { 'content-type' => 'text/plain' }, body]
      end
    end
  end
end
