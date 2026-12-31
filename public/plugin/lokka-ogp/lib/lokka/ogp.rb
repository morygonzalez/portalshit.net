# frozen_string_literal: true

require 'fastimage'
require 'open_graph_reader'
require_relative 'ogp/generator'
require_relative 'ogp/url_guard'
require_relative 'ogp/card'
require_relative 'ogp/local_entry'
require_relative 'ogp/fetcher'
require_relative 'ogp/helpers'
require_relative 'ogp/replacer'
require_relative 'ogp/element'
require_relative 'ogp/creator'

module Lokka
  module OGP
    using RefineHash

    def self.registered(app)
      app.helpers OGP::Helpers

      app.before do
        # 本文中のリンクが自サイト宛かどうかの判定に使う。これがあるので
        # 開発環境の localhost などは設定なしで自ホストとして扱われる。
        RequestStore[:ogp_self_host] ||= request.host

        content_for :header do
          page_profile_measure(:ogp_metadata) { ogp.merge(twitter_card).to_meta_tags }
        end
      end
    end
  end
end

class Entry
  alias _original_body body
  def ogp_fetched_body
    @fetched ||= Lokka::OGP::Replacer.new(_original_body).replace
  end
  alias body ogp_fetched_body

  alias _original_short_body short_body
  def ogp_fetched_short_body
    @short_fetched ||= Lokka::OGP::Replacer.new(_original_short_body).replace
  end
  alias short_body ogp_fetched_short_body
end

# OpenGraphReader は Faraday のデフォルト接続を使うため、ここに SSRF ガードを
# 挟むことで og:* の取得も検証対象になる。Faraday を使っているのは lokka-ogp
# だけなので、デフォルト接続を書き換えても他プラグインへの影響はない。
Faraday.default_connection = Faraday.new(
  headers: { user_agent: 'OpenGraphReader' },
  request: { open_timeout: 5, timeout: 5 }
) do |builder|
  builder.use Lokka::OGP::SafeUrlMiddleware
  builder.adapter Faraday.default_adapter
end
