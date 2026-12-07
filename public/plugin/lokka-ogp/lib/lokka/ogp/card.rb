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
      PROXY_EXCLUDE_REGEXP = /(githubusercontent|=\d|token=\w+)/.freeze

      TEMPLATE = <<~ERUBY
        <div class="ogp">
          <a href="<%= ERB::Util.html_escape(url) %>" class="ogp-link" target="_parent">
            <div class="ogp-element">
              <div class="ogp-image">
                <% if optimized_src %>
                  <picture>
                    <source type="<%= optimized_type %>" srcset="<%= ERB::Util.html_escape(optimized_src) %>">
                <% end %>
                <img src="<%= ERB::Util.html_escape(image_src) %>" alt="<%= ERB::Util.html_escape(title) %>" />
                <% if optimized_src %></picture><% end %>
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
        optimized_type, optimized_src = ImageProxy.optimized_source(image_src)
        ERB.new(TEMPLATE).result(binding)
      end

      def secure_image
        use_proxy? ? ImageProxy.url(image, '200') : image
      end

      def use_proxy?
        image.to_s.start_with?('http') && !image.to_s.match(PROXY_EXCLUDE_REGEXP)
      end
    end
  end
end
