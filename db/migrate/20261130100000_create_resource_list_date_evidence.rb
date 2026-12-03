class CreateResourceListDateEvidence < ActiveRecord::Migration[8.0]
  def change
    create_table :resource_list_date_evidences do |t|
      t.references :website, null: false, foreign_key: true
      t.text :url, null: false
      t.string :language, null: false
      t.string :configuration_digest, null: false
      t.string :status, null: false
      t.jsonb :dates, default: [], null: false
      t.jsonb :evidence, default: {}, null: false
      t.datetime :checked_at, null: false
      t.timestamps
    end
    add_index :resource_list_date_evidences, [:website_id, :url, :language], unique: true,
      name: :unique_resource_list_date_evidence
  end
end
