# frozen_string_literal: true

class CreateResourceListHistoricalChecks < ActiveRecord::Migration[8.0]
  def change
    create_table :resource_list_historical_checks do |t|
      t.references :website, null: false, foreign_key: true
      t.references :webpage, null: false, foreign_key: true
      t.string :configuration_digest, null: false
      t.string :status, null: false
      t.datetime :checked_at, null: false
      t.jsonb :evidence, null: false, default: {}
      t.timestamps
    end
    add_index :resource_list_historical_checks, [:website_id, :webpage_id],
      unique: true, name: "unique_resource_list_historical_check"
  end
end
