# frozen_string_literal: true

require 'digest'
require 'net/http'
require 'timeout'

module Lokka
  module Webmention
    class InvalidURL < StandardError; end

    def self.parse_url(value, keep_fragment: false)
      raise InvalidURL unless value.is_a?(String) && value.bytesize <= 2048

      uri = URI.parse(value)
      raise InvalidURL unless uri.is_a?(URI::HTTP) && uri.hostname.present? && !uri.userinfo && uri.port == uri.default_port

      uri.scheme = uri.scheme.downcase
      uri.host = uri.host.downcase
      uri.path = '/' if uri.path.empty?
      uri.fragment = nil unless keep_fragment
      uri
    rescue URI::Error
      raise InvalidURL
    end

    def self.receive(source, target)
      source = parse_url(source)
      target = parse_url(target)
      raise InvalidURL if InternalMentions::HOSTS.include?(source.host) || !InternalMentions::HOSTS.include?(target.host)

      target = canonical_target(target)
      entry = InternalMentions.new.target_for(target.path)
      raise InvalidURL unless entry.is_a?(Post) && entry.published? && entry.link == target.path && target.query.nil?

      url = source.to_s
      queue = { target_url: target.to_s, verification_token: SecureRandom.hex(16),
                verify_after: Time.current, verification_attempts: 0 }
      mention = Mention.webmentions.create_or_find_by!(target_entry_id: entry.id, source_url_hash: Digest::SHA256.hexdigest(url)) do |row|
        row.source_url = url
        row.assign_attributes(queue)
        row.verification_status = 'pending'
        row.moderation_status = 'pending'
      end
      mention.with_lock do
        next if mention.moderation_status == 'spam' || mention.verification_token

        mention.update!(queue)
      end
    end

    def self.verify_due
      Mention.webmentions.where(verify_after: ..Time.current).order(:verify_after).limit(20).each do |mention|
        verify(mention)
      end
    end

    def self.verify(mention)
      token = mention.with_lock do
        next unless mention.verify_after && mention.verify_after <= Time.current && mention.verification_token

        mention.update!(verify_after: 1.minute.from_now)
        mention.verification_token
      end
      return unless token

      status, title = verification_result(mention)
      notify_author = mention.with_lock do
        next if mention.verification_token != token

        if status == 'failed' && mention.verification_attempts < 3
          attempts = mention.verification_attempts + 1
          mention.update!(verification_attempts: attempts, verify_after: Time.current + (5**attempts).minutes)
          next false
        end

        first_verification = status == 'verified' && mention.verified_at.nil?
        attributes = { verify_after: nil, verification_token: nil }
        if status != 'failed' || mention.verification_status != 'verified'
          attributes.merge!(verification_status: status, title: title)
          attributes[:verified_at] = Time.current if status == 'verified'
        end
        mention.update!(attributes)
        first_verification && mention.moderation_status == 'pending'
      end
      AuthorNotifier.new(mention).deliver if notify_author
    rescue ActiveRecord::RecordNotFound
      nil
    end

    def self.verification_result(mention)
      code, html, base = Fetcher.new.get(mention.source_url)
      return ['deleted'] if code == 410
      return ['failed'] unless code == 200

      doc = Nokogiri::HTML(html)
      target = canonical_target(parse_url(mention.target_url))
      base = document_base(doc, base)
      linked = doc.css('a[href]').any? do |link|
        destination = parse_url(URI.join(base, link['href']).to_s)
        canonical_target(destination) == target
      rescue URI::Error, InvalidURL
        false
      end
      linked ? ['verified', doc.at_css('title')&.text&.scrub&.strip&.slice(0, 255)] : ['deleted']
    rescue Fetcher::Unavailable, InvalidURL
      ['failed']
    end

    def self.canonical_target(uri)
      return uri unless InternalMentions::HOSTS.include?(uri.host)

      URI::HTTPS.build(host: URI(InternalMentions::ORIGIN).host, path: uri.path, query: uri.query)
    end

    def self.document_base(doc, response_url)
      href = doc.at_css('base[href]')&.[]('href')
      href ? URI.join(response_url, href) : response_url
    rescue URI::Error
      response_url
    end
  end
end

require_relative 'webmention/author_notifier'
require_relative 'webmention/fetcher'
require_relative 'webmention/outbox'
