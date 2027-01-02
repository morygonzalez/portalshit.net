# frozen_string_literal: true

require 'uri'
require 'nokogiri'

module Lokka
  class InternalMentions
    ORIGIN = 'https://portalshit.net'
    HOSTS = %w[portalshit.net www.portalshit.net].freeze

    def self.sync(entry_id)
      Entry.transaction do
        entry = Entry.lock.find_by(id: entry_id)
        next unless entry

        new.replace(entry)
      end
    end

    def replace(entry)
      mentions = Mention.internal.where(source_entry_id: entry.id)
      target_ids = entry.published? ? targets(entry) : []
      existing_ids = mentions.pluck(:target_entry_id)
      mentions.where(target_entry_id: existing_ids - target_ids).delete_all
      (target_ids - existing_ids).each do |target_id|
        mentions.create!(target_entry_id: target_id, verification_status: 'verified', moderation_status: 'approved')
      end
    end

    def target_for(path)
      Entry.find_by(id: target_id(path, ManualRedirects.load))
    end

    private

    def targets(entry)
      base = URI.join(ORIGIN, entry.link)
      redirects = ManualRedirects.load
      html = Markup.use_engine(entry.markup, entry.raw_body&.scrub).to_s.scrub
      paths = Nokogiri::HTML.fragment(html).css('a[href]').filter_map do |anchor|
        internal_path(base, anchor['href'])
      end.uniq
      paths.filter_map { |path| target_id(path, redirects) }.uniq - [entry.id]
    end

    def internal_path(base, href)
      url = URI.join(base, href.strip)
      return unless %w[http https].include?(url.scheme) && HOSTS.include?(url.host&.downcase)
      return unless url.port == url.default_port && url.userinfo.nil?

      url.path
    rescue URI::Error, ArgumentError
      nil
    end

    def target_id(path, redirects)
      loop do
        destination = redirects[path] || path.delete_suffix('/')
        break if destination == path || destination.empty?

        path = destination
      end
      return if path == '/'

      if Lokka::PermalinkHelper.custom_permalink?
        entry = Lokka::PermalinkHelper.custom_permalink_entry(path)
        return entry.id if entry&.link == path
      end

      slug = path.delete_prefix('/')
      entry = Entry.find_by(slug: slug)
      entry ||= Entry.find_by(id: slug) if slug.match?(/\A\d+\z/)
      entry&.id
    end
  end
end
