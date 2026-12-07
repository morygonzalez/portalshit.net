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
      'picture > source[srcset]' => 'srcset',
      'img[src]' => 'src',
      'img[srcset]' => 'srcset',
      'video[poster]' => 'poster'
    }.freeze

    def self.plan_entry(entry, exclusions:)
      body = entry.raw_body.to_s
      token = "lokkaimage#{SecureRandom.hex(8)}"
      candidates = {}
      avif_types = {}
      marked = body.gsub(Regexp.union(LEGACY_URL, %r{image/avif}i)) do |raw|
        offset = Regexp.last_match.begin(0)
        if raw.casecmp?('image/avif')
          marker = "image/#{token}type#{avif_types.length}"
          avif_types[marker] = [offset, raw, 'image/webp']
          next marker
        end

        url = raw.delete_suffix(',')
        destination, reason = destination_for(url)
        marker = "https://images.portalshit.net/avif/#{token}n#{candidates.length}n.jpg"
        candidates[marker] = [offset, url, destination, reason]
        "#{marker}#{raw.delete_prefix(url)}"
      end
      return if candidates.empty?

      # Let the entry's own markup engine distinguish image references from code and links.
      # Changes are applied to the original source ranges, preserving its formatting.
      doc = Nokogiri::HTML5.fragment(Markup.use_engine(entry.markup, marked))
      image_markers, type_changes = remove_image_markers(doc, candidates, avif_types)
      remaining = doc.to_html
      other_markers = remaining.scan(marker_pattern(token)).to_h { |marker| [marker, true] }
      type_edits = type_changes.filter_map do |marker, urls|
        if remaining.include?(marker) || urls.any? { |url| other_markers[url] }
          urls.each { |url| other_markers[url] = true }
          next
        end

        avif_types.fetch(marker)
      end
      edits = candidates.filter_map do |marker, (offset, url, destination, reason)|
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
      (edits + type_edits).sort_by(&:first).reverse_each do |offset, old, new|
        rewritten[offset, old.length] = new
      end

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
      when '.gif'
        [nil, 'gif_animation_unverified']
      when '.jpg', '.jpeg', '.png'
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

    def self.remove_image_markers(doc, candidates, avif_types)
      markers = {}
      type_changes = {}
      optimized_pictures = {}
      IMAGE_ATTRIBUTES.each do |selector, attribute|
        doc.css(selector).each do |node|
          next if node.ancestors('pre, code, script, style, template').any?
          next if node.name == 'img' && optimized_pictures[node.parent]

          type = nil
          if node.name == 'source'
            type = node['type']
            urls = []
            ImageProxy.rewrite_srcset(node[attribute]) do |url|
              urls << url
              url
            end
            formats = urls.map { |url| ImageProxy.delivery_format(candidates.dig(url, 2) || url) }.uniq

            # Old gallery HTML explicitly declares AVIF for PNG previews.
            # Change the declaration only when every candidate becomes WebP.
            if avif_types.key?(type)
              if formats == ['webp']
                type_changes[type] = urls.select { |url| candidates.key?(url) }
                node['type'] = type = 'image/webp'
              else
                type = 'image/avif'
              end
            end

            # Keep the PNG fallback when WebP covers every viewport.
            if node['media'].to_s.strip.empty? && type == 'image/webp' && formats == ['webp']
              optimized_pictures[node.parent] = true
            end
          end
          next unless [nil, '', 'image/avif', 'image/webp'].include?(type)

          remove_marker = ->(url) do
            next url unless candidates.key?(url)
            if type && !type.empty?
              format = ImageProxy.delivery_format(candidates.dig(url, 2))
              next url unless type == "image/#{format}"
            end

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
      [markers, type_changes]
    end
    private_class_method :remove_image_markers
  end
end
