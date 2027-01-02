# frozen_string_literal: true

class Mention < ActiveRecord::Base
  belongs_to :target_entry, class_name: 'Entry'
  belongs_to :source_entry, class_name: 'Entry', optional: true

  scope :webmentions, -> { where(kind: 'webmention') }
  scope :public_webmentions, -> { webmentions.where(verification_status: 'verified', moderation_status: 'approved') }
  scope :internal, -> { where(kind: 'internal') }
end
