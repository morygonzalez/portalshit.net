# frozen_string_literal: true

require 'json'
require 'optparse'
require 'time'

filters = {}
OptionParser.new do |parser|
  parser.banner = 'Usage: ruby bin/analyze_page_profiles.rb [options] [puma.log ...]'
  parser.on('--path PATH', 'Public canonical path, e.g. /tags/Docker') { |path| filters[:path] = path }
  parser.on('--since TIME', 'Inclusive ISO 8601 timestamp') { |time| filters[:since] = Time.iso8601(time) }
  parser.on('--until TIME', 'Exclusive ISO 8601 timestamp') { |time| filters[:until] = Time.iso8601(time) }
end.parse!

class ProfileSummary
  def initialize
    @times = []
    @metrics = Hash.new { |hash, key| hash[key] = [0, 0.0] }
    @cache = Hash.new { |hash, key| hash[key] = Hash.new(0) }
  end

  def add(record, cache)
    @times << record.fetch('total_ms')
    %w[sql_count sql_ms sql_cache_hits].each do |key|
      add_metric(key, record[key]) if record[key]
    end
    record.fetch('phases_ms', {}).each { |key, value| add_metric("phase.#{key}", value) }
    record.fetch('counters', {}).each { |key, value| add_metric(key, value) }
    cache.each do |key, counts|
      counts.each { |state, count| @cache[key][state] += count }
    end
  end

  def result
    @times.sort!
    count = @times.size
    slow = @times.count { |ms| ms >= 500 }
    {
      count: count,
      average_ms: (@times.sum / count.to_f).round(2),
      median_ms: ((@times[(count - 1) / 2] + @times[count / 2]) / 2.0).round(2),
      p95_ms: percentile(0.95),
      p99_ms: percentile(0.99),
      max_ms: @times.last,
      slow_count: slow,
      slow_rate: (slow / count.to_f).round(4),
      metrics: @metrics.transform_values do |observations, sum|
        { observations: observations, sum: sum.round(2), average: (sum / observations).round(2) }
      end,
      cache: @cache.transform_values do |counts|
        hit = counts['hit']
        miss = counts['miss']
        { hit: hit, miss: miss, hit_rate: (hit / (hit + miss).to_f).round(4) }
      end
    }
  end

  private

  def percentile(fraction)
    @times[(@times.size * fraction).ceil - 1]
  end

  def add_metric(key, value)
    measure = @metrics[key]
    measure[0] += 1
    measure[1] += value
  end
end

groups = Hash.new { |hash, key| hash[key] = ProfileSummary.new }
malformed = 0
ARGF.each_line do |line|
  homepage = line.start_with?('homepage_profile ')
  next unless homepage || line.start_with?('{')

  begin
    record = JSON.parse(line.delete_prefix('homepage_profile '))
    next unless record.is_a?(Hash) && (homepage || record['event'] == 'page_profile')

    record.merge!('page_type' => 'homepage', 'path' => '/') if homepage
    next if filters[:path] && record['path'] != filters[:path]
    if filters[:since] || filters[:until]
      time = Time.iso8601(record.fetch('timestamp'))
      next if filters[:since] && time < filters[:since]
      next if filters[:until] && time >= filters[:until]
    end

    cache = record.fetch('cache_counts', {}).reject { |_, counts| counts.values.sum.zero? }
    record.fetch('cache', {}).each do |key, state|
      cache[key] = { state => 1 } if %w[hit miss].include?(state)
    end
    group = record.values_at('page_type', 'format', 'status', 'query')
    speed = record.fetch('total_ms') >= 500 ? 'slow' : 'fast'
    groups[group].add(record, cache)
    groups[group + [speed]].add(record, cache)
    cache.each do |name, counts|
      state = counts.keys.select { |key| counts[key].positive? }.sort.join('+')
      groups[group + [nil, name, state]].add(record, cache)
    end
  rescue JSON::ParserError, KeyError, TypeError, ArgumentError
    malformed += 1
  end
end

groups.each do |(page_type, format, status, query, speed, cache_name, cache_state), summary|
  puts JSON.generate(summary.result.merge(page_type: page_type, format: format, status: status, query: query,
                                          speed: speed, cache_name: cache_name, cache_state: cache_state))
end
warn "Skipped #{malformed} malformed log lines" if malformed.positive?
