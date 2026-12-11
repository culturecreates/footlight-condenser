class CreateHealthBaselines < ActiveRecord::Migration[8.0]
  def change
    create_table :health_baselines do |t|
      t.references :website, null: false, index: { unique: true }, foreign_key: { on_delete: :cascade }
      t.datetime :captured_at, null: false
      t.datetime :completed_at, null: false
      t.string :configuration_digest, null: false
      t.integer :payload_version, null: false
      t.jsonb :payload, null: false, default: {}
      t.timestamps
    end
  end
end
