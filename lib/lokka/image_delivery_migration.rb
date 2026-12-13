# frozen_string_literal: true

require 'time'
require_relative 'image_proxy'

module Lokka
  class ImageDeliveryMigration
    LEGACY_URL = %r{(?<![\w:])(?:(?:https?:)?//portalshit\.net)?/imageproxy/}i

    def self.plan_entry(entry, exclusions:)
      body = entry.raw_body.to_s
      urls = []
      rewritten = body.gsub(LEGACY_URL) do |prefix|
        urls << [prefix, ImageProxy::DELIVERY_BASE_URL]
        ImageProxy::DELIVERY_BASE_URL
      end
      return if urls.empty?

      {
        'id' => entry.id,
        'updated_at' => timestamp(entry),
        'before' => body,
        'after' => rewritten,
        'urls' => urls
      }
    end

    def self.update_entry(record, rollback: false)
      before, after = record.values_at(*(rollback ? %w[after before] : %w[before after]))
      Entry.transaction do
        entry = Entry.unscoped.lock.find_by(id: record.fetch('id'))
        next 'missing' unless entry
        next 'edited' unless timestamp(entry) == record.fetch('updated_at')
        next 'already_done' if entry.raw_body == after
        next 'edited' unless entry.raw_body == before

        entry.update_columns(body: after) ? 'updated' : 'edited'
      end
    end

    def self.timestamp(entry)
      entry.updated_at&.utc&.iso8601(6)
    end
    private_class_method :timestamp

  end
end
