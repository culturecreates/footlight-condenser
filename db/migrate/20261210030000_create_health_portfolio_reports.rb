class CreateHealthPortfolioReports < ActiveRecord::Migration[8.0]
  def change
    create_table :health_portfolio_reports do |t|
      t.string :cohort, null: false
      t.string :status, null: false, default: "queued"
      t.string :dispatch_error
      t.datetime :started_at
      t.datetime :completed_at
      t.timestamps
      t.index [:cohort, :id]
      t.index :cohort, unique: true, where: "status IN ('queued', 'running')", name: "one_active_health_portfolio_per_cohort"
    end
    create_table :health_portfolio_report_items do |t|
      t.references :health_portfolio_report, null: false, index: false, foreign_key: { on_delete: :cascade }
      # Preserve the historical selection even if a Website is deleted.
      t.bigint :website_id, null: false
      t.string :website_name, null: false
      t.string :seedurl, null: false
      t.boolean :client, null: false
      t.string :status, null: false, default: "queued"
      t.string :configuration_digest
      t.string :error_code
      t.datetime :started_at
      t.datetime :completed_at
      t.jsonb :summary, null: false, default: {}
      t.jsonb :result, null: false, default: {}
      t.timestamps
      t.index [:health_portfolio_report_id, :website_id], unique: true, name: "index_health_portfolio_items_on_report_and_website"
    end
  end
end
