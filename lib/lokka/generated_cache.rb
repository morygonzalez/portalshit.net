# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'json'
require 'tempfile'

module Lokka
  class GeneratedCache
    Snapshot = Struct.new(:value, :updated_at) do
      def stale?(max_age, now: Time.now)
        now - updated_at >= max_age
      end
    end

    def self.popular_articles(root, locale)
      new(root, "popular-articles-#{locale}") { |value| value.is_a?(String) && !value.strip.empty? }
    end

    def self.popular_keywords(root)
      new(root, 'popular-keywords') { |value| value.is_a?(Array) && value.all?(String) }
    end

    def initialize(root, name, &valid)
      @directory = File.join(root, 'tmp', 'generated_fragments')
      @path = File.join(@directory, "#{name}.json")
      @valid = valid
    end

    def read
      File.open(@path, 'rb') do |file|
        record = JSON.parse(file.read)
        return unless record.is_a?(Hash)

        value = record['value']
        return unless @valid.call(value) && record['checksum'] == checksum(value)

        Snapshot.new(value, file.mtime)
      end
    rescue SystemCallError, IOError, JSON::JSONError, EncodingError
      nil
    end

    def refresh!
      FileUtils.mkdir_p(@directory)
      File.open("#{@path}.lock", 'a') do |lock|
        return false unless lock.flock(File::LOCK_EX | File::LOCK_NB)

        value = yield
        raise ArgumentError, 'Invalid generated cache value' unless @valid.call(value)

        Tempfile.create('.refresh-', @directory) do |file|
          file.write(JSON.generate(value: value, checksum: checksum(value)))
          file.flush
          file.chmod(0o644)
          File.rename(file.path, @path)
        end
        true
      end
    end

    private

    def checksum(value)
      Digest::SHA256.hexdigest(JSON.generate(value))
    end
  end
end
