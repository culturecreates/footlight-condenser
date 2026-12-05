class AddCoordinatedResourceListRefresh < ActiveRecord::Migration[8.0]
  def change
    add_column :websites, :resource_list_refresh_plan, :jsonb, default: {}, null: false
    add_column :websites, :auto_pair_events, :boolean, default: false, null: false
    add_column :websites, :exclude_past_events, :boolean, default: false, null: false

    create_table :resource_list_exclusions do |t|
      t.references :website, null: false, foreign_key: true
      t.text :url, null: false
      t.string :language, null: false
      t.string :reason, null: false, default: "past_event"
      t.string :configuration_digest, null: false
      t.jsonb :evidence, default: {}, null: false
      t.datetime :checked_at, null: false
      t.datetime :retry_at, null: false
      t.timestamps
    end
    add_index :resource_list_exclusions, [:website_id, :url], unique: true

    create_table :resource_list_refresh_runs do |t|
      t.references :website, null: false, foreign_key: true
      t.string :status, null: false, default: "running"
      t.jsonb :details, default: {}, null: false
      t.text :error_message
      t.datetime :completed_at
      t.timestamps
    end
  end
end
