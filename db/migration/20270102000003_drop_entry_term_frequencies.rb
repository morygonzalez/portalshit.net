# frozen_string_literal: true

class DropEntryTermFrequencies < ActiveRecord::Migration[8.1]
  def up
    drop_table :entry_term_frequencies, if_exists: true
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
