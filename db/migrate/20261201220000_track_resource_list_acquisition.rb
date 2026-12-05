class TrackResourceListAcquisition < ActiveRecord::Migration[8.0]
  def change
    add_column :webpages, :resource_list_identity_pending, :boolean, default: false, null: false
    add_column :webpages, :resource_list_refresh_requested_at, :datetime
    add_column :webpages, :resource_list_refreshed_at, :datetime
    add_column :webpages, :resource_list_extraction_digest, :string
    add_column :webpages, :resource_list_fetch_evidence, :jsonb, default: {}, null: false
  end
end
