# frozen_string_literal: true

namespace :mentions do
  desc 'Rebuild references between local articles'
  task :rebuild do
    Entry.find_each { |entry| Lokka::InternalMentions.sync(entry.id) }
  end
end

namespace :mentions do
  desc 'Report differences between the old backlink query and stored references'
  task :compare do
    Post.published.find_each do |target|
      previous_ids = Entry.published.where('body like ?', "%#{target.link}%").pluck(:id)
      current_ids = Mention.internal.where(target_entry_id: target.id).pluck(:source_entry_id)
      removed = (previous_ids - current_ids).sort
      added = (current_ids - previous_ids).sort
      next if removed.empty? && added.empty?

      puts "target=#{target.id} removed=#{removed.inspect} added=#{added.inspect}"
    end
  end
end

namespace :mentions do
  desc 'Verify queued Webmentions'
  task :verify do
    Lokka::Webmention.verify_due
  end
end

namespace :mentions do
  desc 'Send queued Webmentions'
  task :deliver do
    Lokka::Webmention::Outbox.deliver_due
  end
end
