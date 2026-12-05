# frozen_string_literal: true

require 'erb'

module Lokka
  module OGP
    # OGP カードの HTML と画像 URL の組み立て。外部サイトを HTTP で取得する
    # Element と、自サイトの記事を DB から解決する LocalEntry で共有する。
    # 両者がまったく同じマークアップを吐くことで、テーマの CSS を変えずに済む。
    #
    # インクルード先に url / title / description / image / host が必要。
    module Card
      IMAGEPROXY_BASE_URL = 'https://portalshit.net/imageproxy/200'
      IMAGEPROXY_PREFIX_REGEXP = %r{\Ahttps://portalshit\.net/imageproxy/[^/]+/}.freeze
      PROXY_EXCLUDE_REGEXP = /(githubusercontent|=\d|token=\w+)/.freeze

      TEMPLATE = <<~ERUBY
        <div class="ogp">
          <a href="<%= ERB::Util.html_escape(url) %>" class="ogp-link" target="_parent">
            <div class="ogp-element">
              <div class="ogp-image">
                <% if avif_src %>
                  <picture>
                    <source type="image/avif" srcset="<%= ERB::Util.html_escape(avif_src) %>">
                <% end %>
                <img src="<%= ERB::Util.html_escape(image_src) %>" alt="<%= ERB::Util.html_escape(title) %>" />
                <% if avif_src %></picture><% end %>
              </div>
              <div class="ogp-summary">
                <h3><%= ERB::Util.html_escape(title) %></h3>
                <p class="description"><%= ERB::Util.html_escape(description) %></p>
                <p class="host"><%= ERB::Util.html_escape(host) %></p>
              </div>
            </div>
          </a>
        </div>
      ERUBY

      private

      def card_html
        image_src = secure_image
        avif_src = ImageProxy.avif_url(image_src)
        ERB.new(TEMPLATE).result(binding)
      end

      def secure_image
        use_proxy? ? "#{IMAGEPROXY_BASE_URL}/#{unwrap_imageproxy(image)}" : image
      end

      def use_proxy?
        image.to_s.start_with?('http') && !image.to_s.match(PROXY_EXCLUDE_REGEXP)
      end

      # image が既に imageproxy 経由の URL の場合、二重にプロキシしないよう
      # 元の URL まで剥がす（ネストが多重にあっても全部剥がす）。
      def unwrap_imageproxy(url)
        unwrapped = url.to_s
        unwrapped = unwrapped.sub(IMAGEPROXY_PREFIX_REGEXP, '') while unwrapped.match?(IMAGEPROXY_PREFIX_REGEXP)
        unwrapped
      end
    end
  end
end
