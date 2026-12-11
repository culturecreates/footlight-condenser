class CreateEventLifecycleRunsAndDecisions < ActiveRecord::Migration[8.0]
  def change
    create_table :event_lifecycle_runs do |t|
      t.references :website, null: false, foreign_key: { on_delete: :cascade }
      t.string :kind, null: false, default: "stored_pages"
      t.string :mode, null: false
      t.string :status, null: false, default: "queued"
      t.string :configuration_digest, null: false
      t.datetime :reference_time, null: false
      t.jsonb :inputs, null: false, default: {}
      t.jsonb :counts, null: false, default: {}
      t.integer :cursor, null: false, default: 0
      t.integer :batch, null: false, default: 0
      t.datetime :started_at
      t.datetime :completed_at
      t.datetime :last_progress_at
      t.datetime :next_batch_at
      t.string :job_id
      t.string :error_code
      t.timestamps
    end
    add_index :event_lifecycle_runs, :website_id, unique: true,
      where: "kind = 'stored_pages' AND status IN ('queued', 'running', 'waiting', 'enqueue_failed')",
      name: "one_active_stored_event_lifecycle_run"
    add_check_constraint :event_lifecycle_runs, "mode IN ('dry_run', 'apply')", name: "event_lifecycle_run_mode"
    add_check_constraint :event_lifecycle_runs,
      "status IN ('queued', 'running', 'waiting', 'completed', 'failed', 'stale', 'enqueue_failed', 'batch_limit', 'no_progress')",
      name: "event_lifecycle_run_status"

    create_table :event_lifecycle_decisions do |t|
      t.references :event_lifecycle_run, null: false, foreign_key: { on_delete: :cascade }
      t.references :webpage, foreign_key: { on_delete: :nullify }
      t.bigint :original_webpage_id, null: false
      t.string :url, null: false
      t.string :language, null: false
      t.string :rdf_uri, null: false
      t.string :outcome, null: false
      t.string :reason, null: false
      t.jsonb :evidence, null: false, default: {}
      t.datetime :prior_archive_date
      t.datetime :new_archive_date
      t.boolean :applied, null: false, default: false
      t.timestamps
    end
    add_index :event_lifecycle_decisions, [:event_lifecycle_run_id, :original_webpage_id], unique: true, name: "one_event_lifecycle_decision_per_run_page"
    add_check_constraint :event_lifecycle_decisions, "outcome IN ('excluded', 'retained', 'held', 'unavailable')", name: "event_lifecycle_decision_outcome"
  end
end
