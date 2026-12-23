# frozen_string_literal: true

class AddVirtualCanonicalEventIdentities < ActiveRecord::Migration[8.0]
  def change
    add_column :distillator_virtual_document_collections, :canonical_head_template, :string
    add_column :distillator_virtual_document_collections, :canonical_path_prefix, :string
    add_column :webpages, :virtual_canonical_identity_pending, :boolean, default: false, null: false
    add_reference :webpages, :virtual_replaced_by, index: { name: "webpages_virtual_replaced_by" }, foreign_key: { to_table: :webpages, on_delete: :nullify }

    create_table :distillator_virtual_event_identities do |t|
      t.references :collection, null: false, foreign_key: { to_table: :distillator_virtual_document_collections, on_delete: :cascade }, index: false
      t.references :website, null: false, foreign_key: { on_delete: :cascade }, index: false
      t.references :webpage, index: { name: "virtual_identity_webpage" }, foreign_key: { on_delete: :nullify }
      t.references :legacy_webpage, index: { name: "virtual_identity_legacy_webpage" }, foreign_key: { to_table: :webpages, on_delete: :nullify }
      t.string :record_id, null: false
      t.string :canonical_url
      t.string :rdf_uri
      t.string :resolution_method
      t.datetime :resolved_at
      t.datetime :activated_at
      t.datetime :last_attempt_at
      t.string :last_issue
      t.timestamps
      t.index [:collection_id, :record_id], unique: true, name: "virtual_event_identity_record"
      t.index [:website_id, :canonical_url], name: "virtual_event_identity_canonical"
      t.index [:website_id, :rdf_uri], unique: true, name: "virtual_event_identity_rdf"
    end
  end
end
