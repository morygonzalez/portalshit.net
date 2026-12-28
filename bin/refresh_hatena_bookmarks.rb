# frozen_string_literal: true

require 'time'
require_relative '../public/plugin/lokka-popular_entries/lib/lokka/popular_entries/hatena_bookmark_cache'

if Lokka::HatenaBookmarkCache.new(File.expand_path('..', __dir__)).refresh!
  puts "#{Time.now.iso8601} Hatena bookmark ranking refreshed"
end
