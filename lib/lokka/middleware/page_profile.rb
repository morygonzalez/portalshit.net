# frozen_string_literal: true

require 'active_support'
require 'active_support/notifications'
require 'json'
require 'time'

module Lokka
  module Middleware
    class PageProfile
      KEY = :lokka_page_profile
      EXCLUDED_PATH = %r{\A/(?:admin|api)(?:/|\z)}

      class Measurement
        attr_accessor :page_type, :path

        def initialize
          @started = clock
          @phases = Hash.new(0.0)
          @cache = {}
          @sql_count = 0
          @sql_ms = 0.0
          @sql_cache_hits = 0
          @cache_counts = {}
          @counters = Hash.new(0)
        end

        def measure(name)
          started = clock
          yield
        ensure
          @phases[name] += (clock - started) * 1000
        end

        def cache(name, state)
          @cache[name] = state
        end

        def sql(started, finished, payload)
          return if payload[:name] == 'SCHEMA'

          if payload[:cached]
            @sql_cache_hits += 1
          else
            @sql_count += 1
            @sql_ms += (finished - started) * 1000
          end
        end

        def count_cache(name, hits:, misses:)
          counts = (@cache_counts[name] ||= { hit: 0, miss: 0 })
          counts[:hit] += hits
          counts[:miss] += misses
        end

        def increment(name, count)
          @counters[name] += count
        end

        def record(env, response)
          content_type = response && (response[1]['content-type'] || response[1]['Content-Type']).to_s
          format = case content_type
                   when /text\/html/ then 'html'
                   when /text\/markdown/ then 'markdown'
                   else 'other'
                   end
          {
            event: 'page_profile',
            page_type: page_type,
            path: path,
            timestamp: Time.now.utc.iso8601(3),
            status: response && response[0],
            format: format,
            query: !env['QUERY_STRING'].to_s.empty?,
            total_ms: ((clock - @started) * 1000).round(2),
            sql_count: @sql_count,
            sql_cache_hits: @sql_cache_hits,
            sql_ms: @sql_ms.round(2),
            phases_ms: @phases.transform_values { |ms| ms.round(2) },
            cache: @cache,
            cache_counts: @cache_counts,
            counters: @counters
          }
        end

        private

        def clock
          Process.clock_gettime(Process::CLOCK_MONOTONIC)
        end
      end

      def self.current
        Thread.current[KEY]
      end

      def self.measure(name)
        profile = current
        profile ? profile.measure(name) { yield } : yield
      end

      def self.sql_subscription
        @sql_subscription ||= ActiveSupport::Notifications.monotonic_subscribe('sql.active_record') do |_, started, finished, _, payload|
          current&.sql(started, finished, payload)
        end
      end

      def initialize(app, sample_rate: ENV.fetch('PAGE_PROFILE_SAMPLE_RATE', '0'), logger: nil)
        @app = app
        @sample_rate = Float(sample_rate, exception: false)
        @sample_rate = 0 unless @sample_rate && (0..1).cover?(@sample_rate)
        @logger = logger || ->(record) { $stdout.puts(JSON.generate(record)) }
        self.class.sql_subscription
      end

      def call(env)
        return @app.call(env) unless env['REQUEST_METHOD'] == 'GET'

        path = env['PATH_INFO']
        homepage = path == '/'
        unless homepage || (@sample_rate.positive? && !EXCLUDED_PATH.match?(path) && rand < @sample_rate)
          return @app.call(env)
        end

        previous = self.class.current
        profile = Measurement.new
        if homepage
          profile.page_type = :homepage
          profile.path = path
        end
        Thread.current[KEY] = profile
        response = @app.call(env)
      ensure
        if profile
          Thread.current[KEY] = previous
          begin
            @logger.call(profile.record(env, response)) if profile.page_type
          rescue StandardError
            # Preserve the application response or exception if logging fails.
          end
        end
      end
    end
  end
end
