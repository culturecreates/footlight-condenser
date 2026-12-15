class AddBusinessImportanceToWebsitesAndPortfolioItems < ActiveRecord::Migration[8.0]
  def change
    add_column :websites, :business_importance, :integer, default: 0, null: false
    add_check_constraint :websites, "business_importance >= 0 AND business_importance <= 99", name: "website_business_importance_range"
    # Historical report snapshots have no recorded importance; preserve nil.
    add_column :health_portfolio_report_items, :business_importance, :integer
    add_check_constraint :health_portfolio_report_items, "business_importance >= 0 AND business_importance <= 99", name: "health_portfolio_item_business_importance_range"
  end
end
