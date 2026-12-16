class AddPublicationAuthorizationToRefreshCycles < ActiveRecord::Migration[8.0]
  def change
    add_column :distillator_refresh_cycles, :publication_authorization, :jsonb, default: {}, null: false
  end
end
