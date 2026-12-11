class CreateHealthSourceCheckpoints < ActiveRecord::Migration[8.0]
  def change
    create_table :health_source_checkpoints do |t|
      t.references :website, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.datetime :captured_at, null: false
      t.integer :payload_version, null: false
      t.string :configuration_digest, null: false
      t.jsonb :payload, null: false, default: {}
      t.timestamps
      t.index [:website_id, :id]
    end
  end
end
