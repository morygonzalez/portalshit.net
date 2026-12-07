# frozen_string_literal: true

require 'json'
require_relative '../lokka/image_delivery_migration'

namespace :image_delivery do
  desc 'List migration candidates and write a private JSON plan with original bodies (PLAN=path)'
  task :plan do
    path = ENV.fetch('PLAN')
    exclusions = Hash.new(0)
    changes = []
    Lokka::Database.connect
    Entry.unscoped.where('body LIKE ? OR body LIKE ? OR body LIKE ?',
                         '%resources.portalshit.net/%', '%resources.portlashit.net/%', '%/imageproxy/%')
         .find_each do |entry|
      change = Lokka::ImageDeliveryMigration.plan_entry(entry, exclusions: exclusions)
      changes << change if change
    end

    File.open(path, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
      file.write(JSON.pretty_generate('version' => 1, 'entries' => changes))
      file.puts
    end

    formats = { 'avif' => 0, 'webp' => 0 }
    changes.each do |change|
      change.fetch('urls').each do |old, new|
        formats[Lokka::ImageProxy.delivery_format(new)] += 1
        puts "#{change.fetch('id')}\t#{old}\t#{new}"
      end
    end
    puts JSON.generate(entries: changes.size, avif_urls: formats.fetch('avif'), webp_urls: formats.fetch('webp'),
                       exclusions: exclusions.sort.to_h)
  end

  %i[apply rollback].each do |mode|
    desc "#{mode.capitalize} a reviewed image URL migration plan (PLAN=path)"
    task mode do
      plan = JSON.parse(File.read(ENV.fetch('PLAN')))
      abort 'Unsupported image delivery plan' unless plan.fetch('version') == 1

      records = plan.fetch('entries')
      ids = records.map do |record|
        id, before, after = record.values_at('id', 'before', 'after')
        abort 'Invalid image delivery plan entry' unless id.is_a?(Integer) &&
          before.is_a?(String) && after.is_a?(String) && before != after && record.key?('updated_at')
        id
      end
      abort 'Duplicate entries in image delivery plan' unless ids.uniq == ids

      Lokka::Database.connect
      counts = Hash.new(0)
      records.each do |record|
        status = Lokka::ImageDeliveryMigration.update_entry(record, rollback: mode == :rollback)
        counts[status] += 1
        puts "#{record.fetch('id')}\t#{status}"
      end
      puts JSON.generate(counts)
    end
  end
end
