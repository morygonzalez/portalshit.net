# frozen_string_literal: true

module Lokka
  module Referrerable
    def self.registered(app); end
  end

  module Helpers
    def referrers
      sources = Mention.internal.where(target_entry_id: @entry.id).select(:source_entry_id)
      Entry.includes(:category).published.where(id: sources)
    end
  end
end
