# frozen_string_literal: true

class Mention < ActiveRecord::Base
  belongs_to :target_entry, class_name: 'Entry'
  belongs_to :source_entry, class_name: 'Entry', optional: true

  scope :internal, -> { where(kind: 'internal') }
end
