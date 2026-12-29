# frozen_string_literal: true

require_relative '../init'
require 'lokka/refresh_homepage_caches'

$stdout.sync = true
exit Lokka::RefreshHomepageCaches.new.run
