class CreateEntityReviewOperations < ActiveRecord::Migration[8.0]
  def change
    create_table :entity_review_operations do |t|
      t.uuid :request_key, null: false
      t.string :kind, null: false
      t.string :input_digest, null: false
      t.references :website, foreign_key: { on_delete: :nullify }
      t.references :statement, foreign_key: { on_delete: :nullify }
      t.string :resource_uri
      t.jsonb :before_state, null: false, default: {}
      t.jsonb :after_state, null: false, default: {}
      t.jsonb :details, null: false, default: {}
      t.timestamps
    end
    add_index :entity_review_operations, :request_key, unique: true
    create_table :entity_external_identifiers do |t|
      t.string :provider, null: false
      t.string :value, null: false
      t.string :resource_uri, null: false
      t.timestamps
    end
    add_index :entity_external_identifiers, [:provider, :value], unique: true
    add_index :entity_external_identifiers, :resource_uri
  end
end
