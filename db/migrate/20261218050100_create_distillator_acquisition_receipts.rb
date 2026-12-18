class CreateDistillatorAcquisitionReceipts < ActiveRecord::Migration[8.0]
  def change
    create_table :distillator_acquisition_receipts do |t|
      t.references :refresh_cycle, foreign_key: { to_table: :distillator_refresh_cycles, on_delete: :nullify }
      t.bigint :original_cycle_id, null: false
      t.string :provider, null: false
      t.string :execution_id, null: false
      t.jsonb :result_evidence, null: false
      t.datetime :payload_verified_at
      t.timestamps
      t.index [:original_cycle_id, :provider, :execution_id], unique: true, name: "unique_acquisition_execution"
    end
  end
end
