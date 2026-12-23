# frozen_string_literal: true

module Lokka
  module Middleware
    class ForceUtf8
      def initialize(app)
        @app = app
      end

      def call(env)
        %w[PATH_INFO REQUEST_URI REQUEST_PATH QUERY_STRING].each do |key|
          next unless env[key].is_a?(String)

          env[key] = env[key].dup.force_encoding(Encoding::UTF_8)
          if key == 'PATH_INFO' && !valid_path?(env[key])
            return [400, { 'content-type' => 'text/plain' }, ['Bad Request']]
          end

          unless env[key].valid_encoding?
            env[key] = env[key].encode(Encoding::UTF_8, Encoding::ASCII_8BIT,
                                       invalid: :replace, undef: :replace, replace: '?')
          end
        end

        @app.call(env)
      end

      private

      def valid_path?(path)
        return false unless path.valid_encoding?

        !path.include?('%') || Rack::Utils.unescape_path(path).valid_encoding?
      end
    end
  end
end
