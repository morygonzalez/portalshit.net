# frozen_string_literal: true

module Lokka
  module Webmention
    class AuthorNotifier
      def initialize(mention)
        @mention = mention
      end

      def deliver
        return if Lokka.test?

        entry = @mention.target_entry
        return unless entry&.published?

        author_email = entry.user&.email
        return if author_email.blank?

        credentials = Aws::Credentials.new(Option.aws_access_key_id, Option.aws_secret_access_key)
        client = Aws::SESV2::Client.new(credentials: credentials, region: 'us-east-1')
        subject = "Webmention が届きました - #{entry.title}"
        subject = "[#{Lokka.env}] #{subject}" unless Lokka.production?
        body = <<~TEXT
          外部サイトからの記事へのリンクを確認しました。

          記事: #{entry.title}
          参照元: #{@mention.source_url}

          承認・却下: #{InternalMentions::ORIGIN}/admin/webmentions
        TEXT
        client.send_email(
          from_email_address: ENV.fetch('SES_FROM_ADDRESS', 'portal shit! <info@portalshit.net>'),
          destination: { to_addresses: [author_email] },
          content: { simple: { subject: { data: subject, charset: 'UTF-8' },
                               body: { text: { data: body, charset: 'UTF-8' } } } }
        )
      rescue Aws::SESV2::Errors::ServiceError, Seahorse::Client::NetworkingError, Aws::Errors::MissingCredentialsError => e
        warn "Webmention author notification failed (mention_id=#{@mention.id}): #{e.class}"
      end
    end
  end
end
