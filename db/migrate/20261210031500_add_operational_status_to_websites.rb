class AddOperationalStatusToWebsites < ActiveRecord::Migration[8.0]
  def change
    add_column :websites, :operational_status, :string, null: false, default: "active"
    add_check_constraint :websites, "operational_status IN ('active', 'inactive')", name: "website_operational_status_allowed"
  end
end
