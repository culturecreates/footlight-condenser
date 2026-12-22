class CreateDistillatorPublications < ActiveRecord::Migration[8.0]
  def change
    create_table :distillator_publications do |t|
      t.references :website, foreign_key: { on_delete: :nullify }
      t.references :refresh_cycle, foreign_key: { to_table: :distillator_refresh_cycles, on_delete: :nullify }
      t.string :artifact, null: false
      t.string :version, null: false
      t.string :dataset_uri, null: false
      t.string :download_url, null: false
      t.string :sha256, null: false
      t.bigint :byte_size, null: false
      t.integer :eligible_event_count, null: false
      t.integer :conversion_exclusion_count, null: false
      t.integer :emitted_event_node_count, null: false
      t.jsonb :local_outcomes, default: {}, null: false
      t.datetime :stored_at
      t.datetime :submission_attempted_at
      t.datetime :submission_accepted_at
      t.integer :submission_http_code
      t.datetime :registration_confirmed_at
      t.datetime :manifest_stored_at
      t.string :manifest_error
      t.string :failure_stage
      t.timestamps
      t.index :dataset_uri, unique: true
      t.index [:artifact, :version], unique: true
      t.index [:website_id, :created_at, :id], name: "publication_website_history"
    end
    add_reference :messages, :publication, foreign_key: { to_table: :distillator_publications }
  end
end
