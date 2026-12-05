class CreateAdaptiveFetchPacing < ActiveRecord::Migration[8.0]
  def change
    add_column :websites, :fetch_pacing_mode, :string, default: "off", null: false
    add_column :websites, :fetch_pacing_min_delay_ms, :integer
    create_table :distillator_fetch_host_profiles do |t|
      t.string :host, null: false
      t.string :mode, default: "inherit", null: false
      t.integer :delay_ms, default: 5000, null: false
      t.integer :min_delay_ms, default: 1000, null: false
      t.integer :max_delay_ms, default: 60000, null: false
      t.float :latency_ema_ms
      t.integer :success_streak, default: 0, null: false
      t.integer :failure_streak, default: 0, null: false
      t.bigint :requests_count, default: 0, null: false
      t.datetime :next_request_at
      t.datetime :cooldown_until
      t.datetime :suspended_at
      t.string :suspension_reason
      t.datetime :last_increase_at
      t.datetime :last_request_at
      t.datetime :last_enforced_at
      t.datetime :last_throttled_at
      t.string :last_outcome
      t.integer :last_status
      t.timestamps
    end
    add_index :distillator_fetch_host_profiles, :host, unique: true
    create_table :distillator_fetch_host_sites do |t|
      t.references :profile, null: false, foreign_key: { to_table: :distillator_fetch_host_profiles }
      t.references :website, null: false, foreign_key: true
      t.bigint :requests_count, default: 0, null: false
      t.string :last_outcome
      t.datetime :last_seen_at
      t.timestamps
    end
    add_index :distillator_fetch_host_sites, [:profile_id, :website_id], unique: true, name: :unique_fetch_host_site
    create_table :distillator_fetch_attempts do |t|
      t.references :profile, null: false, foreign_key: { to_table: :distillator_fetch_host_profiles }
      t.bigint :website_id
      t.string :token, null: false
      t.string :mode, null: false
      t.string :status, default: "running", null: false
      t.string :outcome
      t.integer :http_status
      t.float :duration_ms
      t.datetime :started_at, null: false
      t.datetime :finished_at
      t.timestamps
    end
    add_index :distillator_fetch_attempts, :token, unique: true
    create_table :distillator_fetch_deferred_jobs do |t|
      t.bigint :profile_id
      t.string :active_job_id, null: false
      t.string :job_class, null: false
      t.string :status, null: false
      t.string :reason, null: false
      t.jsonb :job_payload, default: {}, null: false
      t.datetime :retry_at
      t.integer :deferrals, default: 0, null: false
      t.integer :failed_fetches, default: 0, null: false
      t.timestamps
    end
    add_index :distillator_fetch_deferred_jobs, :active_job_id, unique: true, name: :unique_fetch_deferred_job
    create_table :distillator_fetch_pacing_receipts do |t|
      t.string :active_job_id, null: false
      t.string :kind, null: false
      t.integer :position, null: false
      t.string :request_digest, null: false
      t.jsonb :payload, null: false
      t.datetime :completed_at
      t.timestamps
    end
    add_index :distillator_fetch_pacing_receipts, [:active_job_id, :kind, :position], unique: true, name: :unique_fetch_pacing_receipt
    create_table :distillator_refresh_cycles do |t|
      t.references :website, null: false, foreign_key: true
      t.string :status, default: "building", null: false
      t.text :root_url, null: false
      t.text :error_message
      t.datetime :completed_at
      t.datetime :queue_completed_at
      t.timestamps
    end
    add_index :distillator_refresh_cycles, :website_id, unique: true,
      where: "status IN ('building', 'running', 'blocked', 'ready', 'exporting', 'failed')", name: :one_open_refresh_cycle
    create_table :distillator_refresh_tasks do |t|
      t.references :cycle, null: false, foreign_key: { to_table: :distillator_refresh_cycles }
      t.string :active_job_id, null: false
      t.string :job_class, null: false
      t.string :status, default: "queued", null: false
      t.jsonb :job_payload, default: {}, null: false
      t.text :error_message
      t.datetime :retry_at
      t.datetime :completed_at
      t.timestamps
    end
    add_index :distillator_refresh_tasks, :active_job_id, unique: true, name: :unique_distillator_refresh_task
  end
end
