# frozen_string_literal: true

class CreateDistillatorVirtualDocuments < ActiveRecord::Migration[8.0]
  def change
    create_table :distillator_virtual_document_collections do |t|
      t.references :website, null: false, foreign_key: { on_delete: :cascade }, index: { name: "virtual_collections_website" }
      t.references :resource_list, null: false, foreign_key: { to_table: :webpages, on_delete: :cascade },
        index: { unique: true, name: "virtual_collections_root" }
      t.string :source_url, null: false
      t.string :id_key, null: false, default: "id"
      t.timestamps
    end

    create_table :distillator_virtual_document_bodies do |t|
      t.references :collection, null: false, foreign_key: { to_table: :distillator_virtual_document_collections, on_delete: :cascade }, index: false
      t.string :sha256, null: false
      t.text :body, null: false
      t.timestamps
      t.index [:collection_id, :sha256], unique: true, name: "virtual_bodies_collection_hash"
    end

    create_table :distillator_virtual_document_generations do |t|
      t.references :collection, null: false, foreign_key: { to_table: :distillator_virtual_document_collections, on_delete: :cascade }, index: false
      t.string :attempt_key, null: false
      t.string :projection_revision, null: false
      t.string :raw_sha256, null: false
      t.string :collection_sha256, null: false
      t.datetime :verified_at, null: false
      t.jsonb :manifest, null: false
      t.jsonb :inventory_changes, null: false
      t.timestamps
      t.index [:collection_id, :attempt_key], unique: true, name: "virtual_generations_attempt"
      t.index [:collection_id, :id], name: "virtual_generations_latest"
    end
  end
end
