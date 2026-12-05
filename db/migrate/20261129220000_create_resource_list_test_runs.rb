# frozen_string_literal: true

class CreateResourceListTestRuns < ActiveRecord::Migration[8.0]
  def change
    create_table :resource_list_test_runs do |t|
      t.references :website, null: false, foreign_key: true
      t.string :status, null: false, default: "queued"
      t.jsonb :details, null: false, default: {}
      t.text :error_message
      t.datetime :started_at
      t.datetime :completed_at
      t.timestamps
    end
    add_index :resource_list_test_runs, [:website_id, :id], name: "index_resource_list_test_runs_latest"
  end
end
