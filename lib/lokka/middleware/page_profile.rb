# frozen_string_literal: true

require_relative 'homepage_profile'

module Lokka
  module Middleware
    class PageProfile
      KEY = :lokka_page_profile
      EXCLUDED_PATH = %r{\A/(?:admin|api)(?:/|\z)}

      class Measurement < HomepageProfile::Measurement
        attr_accessor :page_type, :path

        def initialize
          super
          @sql_cache_hits = 0
          @cache_counts = {}
          @counters = Hash.new(0)
        end

        def sql(started, finished, payload)
          @sql_cache_hits += 1 if payload[:cached] && payload[:name] != 'SCHEMA'
          super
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
          super.merge(page_type: page_type, path: path, sql_cache_hits: @sql_cache_hits,
                      cache_counts: @cache_counts, counters: @counters)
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
        @logger = logger || ->(record) { $stdout.puts(JSON.generate(record.merge(event: 'page_profile'))) }
        self.class.sql_subscription if @sample_rate.positive?
      end

      def call(env)
        return @app.call(env) unless @sample_rate.positive? && env['REQUEST_METHOD'] == 'GET'

        path = env['PATH_INFO']
        return @app.call(env) if path == '/' || EXCLUDED_PATH.match?(path) || rand >= @sample_rate

        previous = self.class.current
        profile = Measurement.new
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
