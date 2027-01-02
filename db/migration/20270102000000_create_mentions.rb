# frozen_string_literal: true

class CreateMentions < ActiveRecord::Migration[6.1]
  def change
    create_table :mentions do |t|
      t.references :target_entry, type: :integer, null: false, foreign_key: { to_table: :entries, on_delete: :cascade }, index: false
      t.references :source_entry, type: :integer, foreign_key: { to_table: :entries, on_delete: :cascade }
      t.string :kind, null: false
      t.text :source_url
      t.string :source_url_hash, limit: 64
      t.string :verification_status, null: false
      t.string :moderation_status, null: false
      t.timestamps

      t.index %i[target_entry_id source_entry_id], unique: true
      t.index %i[target_entry_id source_url_hash], unique: true
    end
  end
end
