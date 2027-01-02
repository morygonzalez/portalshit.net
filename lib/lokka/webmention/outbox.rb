# frozen_string_literal: true

module Lokka
  module Webmention
    module Outbox
      MAX_ATTEMPTS = 4
      BATCH_SIZE = 10

      def self.sync(entry, removing: false)
        deliveries = WebmentionDelivery.where(source_entry_id: entry.id)
        if removing || !entry.published?
          deliveries.where(linked: true).find_each { |delivery| retire(delivery) }
          return
        end

        source = URI.join(InternalMentions::ORIGIN, entry.link)
        targets = external_links(entry, source)
        deliveries.where(linked: true).find_each do |delivery|
          retire(delivery) if delivery.source_url != source.to_s || !targets.include?(delivery.target_url)
        end

        targets.each do |target|
          source_url = source.to_s
          hash = Digest::SHA256.hexdigest([source_url, target].join("\0"))
          delivery = WebmentionDelivery.create_or_find_by!(url_pair_hash: hash) do |row|
            row.assign_attributes(source_entry_id: entry.id, source_url: source_url, target_url: target,
                                  linked: true, status: 'pending', revision: SecureRandom.hex(16),
                                  next_attempt_at: Time.current)
          end
          next if delivery.previously_new_record?

          delivery.with_lock do
            delivery.source_entry_id = entry.id
            delivery.enqueue!(linked: true)
          end
        end
      end

      def self.external_links(entry, source)
        html = Markup.use_engine(entry.markup, entry.raw_body&.scrub).to_s.scrub
        Nokogiri::HTML.fragment(html).css('a[href]').filter_map do |anchor|
          url = Webmention.parse_url(URI.join(source, anchor['href'].strip).to_s, keep_fragment: true)
          url.to_s unless InternalMentions::HOSTS.include?(url.host)
        rescue URI::Error, InvalidURL
          nil
        end.uniq
      end

      def self.retire(delivery)
        delivery.with_lock do
          next unless delivery.linked?

          if delivery.sent_at || delivery.endpoint_url || delivery.status == 'sending'
            delivery.enqueue!(linked: false)
          else
            delivery.update!(linked: false, status: 'cancelled', revision: SecureRandom.hex(16),
                             next_attempt_at: nil, last_error: nil)
          end
        end
      end

      def self.deliver_due
        WebmentionDelivery.where(next_attempt_at: ..Time.current).order(:next_attempt_at, :id).
          limit(BATCH_SIZE).each { |delivery| deliver(delivery) }
      end

      def self.deliver(delivery)
        revision = delivery.with_lock do
          next unless delivery.next_attempt_at && delivery.next_attempt_at <= Time.current

          delivery.update!(status: 'sending', next_attempt_at: 1.minute.from_now, attempts: delivery.attempts + 1)
          delivery.revision
        end
        return unless revision

        sender = Sender.new
        endpoint = sender.discover(delivery.target_url)
        if endpoint.nil?
          finish(delivery, revision, status: 'unsupported')
          return
        end

        current = finish(delivery, revision, endpoint_url: endpoint, next_attempt_at: 1.minute.from_now,
                         status: 'sending')
        return unless current

        sender.send_notification(endpoint, source: delivery.source_url, target: delivery.target_url)
        finish(delivery, revision, status: 'sent', sent_at: Time.current, last_error: nil)
      rescue Fetcher::Unavailable, Sender::DeliveryError => e
        retry_at = (5**delivery.attempts).minutes.from_now if delivery.attempts < MAX_ATTEMPTS
        finish(delivery, revision, status: 'failed', next_attempt_at: retry_at,
               last_error: e.is_a?(Sender::DeliveryError) ? e.message : 'Connection or discovery failed')
      end

      def self.finish(delivery, revision, **attributes)
        delivery.with_lock do
          next false unless delivery.revision == revision

          delivery.update!({ next_attempt_at: nil }.merge(attributes))
        end
      end
      private_class_method :external_links, :retire, :deliver, :finish
    end
  end
end

require_relative 'sender'
