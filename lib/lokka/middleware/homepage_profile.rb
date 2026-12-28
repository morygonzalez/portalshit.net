# frozen_string_literal: true

require 'active_support'
require 'active_support/notifications'
require 'json'
require 'time'

module Lokka
  module Middleware
    class HomepageProfile
      class Measurement
        def initialize
          @started = clock
          @phases = Hash.new(0.0)
          @starts = {}
          @cache = {}
          @sql_count = 0
          @sql_ms = 0.0
        end

        def measure(name)
          started = clock
          yield
        ensure
          @phases[name] += (clock - started) * 1000
        end

        def start(name)
          @starts[name] = clock
        end

        def finish(name)
          started = @starts.delete(name)
          @phases[name] += (clock - started) * 1000 if started
        end

        def cache(name, state)
          @cache[name] = state
        end

        def sql(started, finished, payload)
          return if payload[:cached] || payload[:name] == 'SCHEMA'

          @sql_count += 1
          @sql_ms += (finished - started) * 1000
        end

        def record(env, response)
          content_type = response && (response[1]['content-type'] || response[1]['Content-Type']).to_s
          format = case content_type
                   when /text\/html/ then 'html'
                   when /text\/markdown/ then 'markdown'
                   else 'other'
                   end
          {
            timestamp: Time.now.utc.iso8601(3),
            status: response && response[0],
            format: format,
            query: !env['QUERY_STRING'].to_s.empty?,
            total_ms: ((clock - @started) * 1000).round(2),
            sql_count: @sql_count,
            sql_ms: @sql_ms.round(2),
            phases_ms: @phases.transform_values { |ms| ms.round(2) },
            cache: @cache
          }
        end

        private

        def clock
          Process.clock_gettime(Process::CLOCK_MONOTONIC)
        end
      end

      def initialize(app, logger: nil)
        @app = app
        @logger = logger || ->(record) { $stdout.puts("homepage_profile #{JSON.generate(record)}") }
      end

      def call(env)
        return @app.call(env) unless env['REQUEST_METHOD'] == 'GET' && env['PATH_INFO'] == '/'

        profile = Measurement.new
        env['lokka.homepage_profile'] = profile
        thread = Thread.current
        fiber = Fiber.current
        callback = lambda do |_, started, finished, _, payload|
          profile.sql(started, finished, payload) if Thread.current.equal?(thread) && Fiber.current.equal?(fiber)
        end
        response = ActiveSupport::Notifications.subscribed(callback, 'sql.active_record', monotonic: true) do
          @app.call(env)
        end
        response
      ensure
        if profile
          begin
            @logger.call(profile.record(env, response))
          rescue StandardError
            # Profiling must not change the response or mask the original exception.
          ensure
            env.delete('lokka.homepage_profile')
          end
        end
      end
    end
  end
end
