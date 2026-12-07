# frozen_string_literal: true

require 'securerandom'
require 'time'
require_relative 'image_proxy'

module Lokka
  class ImageDeliveryMigration
    LEGACY_URL = %r{
      (?<![\w:/])
      (?:
        (?:https://portalshit\.net)?/imageproxy/
        | (?:https?:)?//resources\.port(?:al|la)shit\.net/
      )
      [^\s<>"'\x60()\[\]]+
    }ix
    IMAGE_ATTRIBUTES = {
      'img[src]' => 'src',
      'img[srcset], picture > source[srcset]' => 'srcset',
      'video[poster]' => 'poster'
    }.freeze

    def self.plan_entry(entry, exclusions:)
      body = entry.raw_body.to_s
      token = "lokkaimage#{SecureRandom.hex(8)}"
      candidates = []
      marked = body.gsub(LEGACY_URL) do |raw|
        match = Regexp.last_match
        url = raw.delete_suffix(',')
        destination, reason = destination_for(url)
        marker = "https://images.portalshit.net/avif/#{token}n#{candidates.length}n.jpg"
        candidates << [match.begin(0), url, destination, reason, marker]
        "#{marker}#{raw.delete_prefix(url)}"
      end
      return if candidates.empty?

      # Let the entry's own markup engine distinguish image references from code and links.
      # Changes are applied to the original source ranges, preserving its formatting.
      doc = Nokogiri::HTML.fragment(Markup.use_engine(entry.markup, marked))
      image_markers = remove_image_markers(doc, token)
      other_markers = doc.to_html.scan(marker_pattern(token)).to_h { |marker| [marker, true] }
      edits = candidates.filter_map do |offset, url, destination, reason, marker|
        if !image_markers[marker] || other_markers[marker]
          reason = 'outside_supported_image_attribute'
        end
        if reason
          exclusions[reason] += 1
          next
        end

        [offset, url, destination]
      end
      return if edits.empty?

      rewritten = body.dup
      edits.reverse_each { |offset, old, new| rewritten[offset, old.length] = new }

      {
        'id' => entry.id,
        'updated_at' => timestamp(entry),
        'before' => body,
        'after' => rewritten,
        'urls' => edits.map { |_, old, new| [old, new] }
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

    def self.destination_for(url)
      source = url.start_with?('//') ? "https:#{url}" : url
      original = ImageProxy.original_url(source)
      uri = URI.parse(original)
      return [nil, 'unverified_hostname'] if uri.host&.casecmp?('resources.portlashit.net')
      return [nil, 'other_hostname'] unless uri.host&.casecmp?('resources.portalshit.net')

      case File.extname(uri.path).downcase
      when '.png'
        [nil, 'lossless_webp_unavailable']
      when '.gif'
        [nil, 'gif_animation_unverified']
      when '.jpg', '.jpeg'
        target = ImageProxy.delivery_url(source)
        [target, target ? nil : 'unsupported_proxy_options_or_path']
      else
        [nil, 'unsupported_extension']
      end
    rescue URI::InvalidURIError
      [nil, 'invalid_url']
    end
    private_class_method :destination_for

    def self.marker_pattern(token)
      %r{https://images\.portalshit\.net/avif/#{token}n\d+n\.jpg}
    end
    private_class_method :marker_pattern

    def self.remove_image_markers(doc, token)
      markers = {}
      pattern = marker_pattern(token)
      IMAGE_ATTRIBUTES.each do |selector, attribute|
        doc.css(selector).each do |node|
          next if node.ancestors('pre, code, script, style, template').any?
          next if node.name == 'source' && ![nil, '', 'image/avif'].include?(node['type'])

          remove_marker = ->(url) do
            next url unless url.match?(/\A#{pattern}\z/)

            markers[url] = true
            ''
          end
          node[attribute] =
            if attribute == 'srcset'
              ImageProxy.rewrite_srcset(node[attribute], &remove_marker)
            else
              remove_marker.call(node[attribute])
            end
        end
      end
      markers
    end
    private_class_method :remove_image_markers
  end
end
