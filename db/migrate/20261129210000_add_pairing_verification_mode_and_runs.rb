# frozen_string_literal: true

class AddPairingVerificationModeAndRuns < ActiveRecord::Migration[8.0]
  def change
    add_column :websites, :pairing_verification_mode, :string, default: "fast", null: false
    add_check_constraint :websites, "pairing_verification_mode IN ('fast', 'strict')",
      name: "website_pairing_verification_mode_allowed"

    create_table :pairing_verification_runs do |t|
      t.references :website, null: false, foreign_key: true, index: true
      t.string :snapshot_digest, limit: 64, null: false
      t.string :status, limit: 24, null: false
      t.jsonb :details, default: {}, null: false
      t.timestamps
    end
    add_index :pairing_verification_runs, [:website_id, :id],
      name: "index_pairing_verification_runs_latest"
    add_check_constraint :pairing_verification_runs,
      "status IN ('verified', 'blocked', 'inconclusive')",
      name: "pairing_verification_run_status_allowed"
  end
end
