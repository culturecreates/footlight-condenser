class CreateDistillatorAcquisitionExecutions < ActiveRecord::Migration[8.0]
  def change
    create_table :distillator_acquisition_executions do |t|
      t.references :refresh_cycle, foreign_key: { to_table: :distillator_refresh_cycles, on_delete: :nullify }
      t.bigint :original_cycle_id, null: false
      t.string :repository, null: false
      t.bigint :workflow_id, null: false
      t.string :ref, null: false
      t.string :status, null: false
      t.bigint :run_id
      t.integer :run_attempt
      t.string :remote_status
      t.string :remote_conclusion
      t.string :head_sha
      t.datetime :observed_at
      t.references :acquisition_receipt, foreign_key: { to_table: :distillator_acquisition_receipts, on_delete: :nullify },
        index: { name: "index_distillator_acquisition_executions_on_acquisition_receipt_id" }
      t.timestamps
      t.index :original_cycle_id, unique: true, name: "unique_acquisition_cycle_dispatch"
      t.index [:repository, :run_id], unique: true, name: "unique_acquisition_remote_run"
    end
  end
end
