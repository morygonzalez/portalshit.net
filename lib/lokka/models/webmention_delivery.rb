# frozen_string_literal: true

class WebmentionDelivery < ActiveRecord::Base
  belongs_to :source_entry, class_name: 'Entry', optional: true

  def enqueue!(linked:)
    update!(linked: linked, status: 'pending', revision: SecureRandom.hex(16),
            next_attempt_at: Time.current, attempts: 0, last_error: nil)
  end
end
