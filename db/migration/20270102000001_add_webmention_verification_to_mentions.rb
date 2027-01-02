# frozen_string_literal: true

class AddWebmentionVerificationToMentions < ActiveRecord::Migration[6.1]
  def change
    add_column :mentions, :target_url, :text
    add_column :mentions, :title, :string
    add_column :mentions, :verified_at, :datetime
    add_column :mentions, :verification_token, :string, limit: 32
    add_column :mentions, :verify_after, :datetime
    add_column :mentions, :verification_attempts, :integer, default: 0, null: false
    add_index :mentions, %i[kind verify_after]
  end
end
