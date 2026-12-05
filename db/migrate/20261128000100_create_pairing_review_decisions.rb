# frozen_string_literal: true

class CreatePairingReviewDecisions < ActiveRecord::Migration[8.0]
  def change
    create_table :pairing_review_decisions do |t|
      t.references :website, null: false, foreign_key: true
      t.string :en_url, null: false, limit: 2048
      t.string :fr_url, limit: 2048
      t.string :action, null: false, limit: 16
      t.string :reviewer, null: false, limit: 120
      t.text :note
      t.string :inventory_digest, limit: 64
      t.timestamps
    end

    # Append-only history. A website lock serializes decisions; the most
    # recent action for an exact EN URL is authoritative *review metadata*,
    # not a declaration of RDF identity or import authorization.
    add_index :pairing_review_decisions, [:website_id, :id],
      name: "index_pairing_reviews_on_website_and_id"
    add_check_constraint :pairing_review_decisions,
      "action IN ('pair', 'unpair', 'automatic')", name: "pairing_review_action_allowed"
    add_check_constraint :pairing_review_decisions,
      "(action = 'pair' AND fr_url IS NOT NULL) OR (action <> 'pair' AND fr_url IS NULL)",
      name: "pairing_review_counterpart_required_for_pair"
  end
end
