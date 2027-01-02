# frozen_string_literal: true

class CreateWebmentionDeliveries < ActiveRecord::Migration[6.1]
  def change
    create_table :webmention_deliveries do |t|
      t.references :source_entry, type: :integer, foreign_key: { to_table: :entries, on_delete: :nullify }
      t.text :source_url, null: false
      t.text :target_url, null: false
      t.string :url_pair_hash, limit: 64, null: false
      t.text :endpoint_url
      t.boolean :linked, null: false
      t.string :status, null: false
      t.string :revision, limit: 32, null: false
      t.integer :attempts, null: false, default: 0
      t.string :last_error
      t.datetime :next_attempt_at
      t.datetime :sent_at
      t.timestamps

      t.index :url_pair_hash, unique: true
      t.index :next_attempt_at
    end
  end
end
