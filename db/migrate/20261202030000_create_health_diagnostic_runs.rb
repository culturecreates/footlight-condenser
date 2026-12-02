class CreateHealthDiagnosticRuns < ActiveRecord::Migration[8.0]
  def change
    create_table :health_diagnostic_runs do |t|
      t.references :website, null: false, foreign_key: { on_delete: :cascade }
      t.references :webpage, foreign_key: { on_delete: :cascade }
      t.string :status, null: false, default: "queued"
      t.string :configuration_digest, null: false
      t.jsonb :options, null: false, default: {}
      t.jsonb :result, null: false, default: {}
      t.string :error_code
      t.datetime :started_at
      t.datetime :completed_at
      t.timestamps
    end
    add_index :health_diagnostic_runs, "website_id, COALESCE(webpage_id, 0)", unique: true,
      where: "status IN ('queued', 'running')", name: "one_active_health_diagnostic_per_scope"
  end
end
