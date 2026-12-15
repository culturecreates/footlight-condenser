class CreateHealthRankingAudits < ActiveRecord::Migration[8.0]
  def change
    create_table :health_ranking_audits do |t|
      t.date :scheduled_on
      t.datetime :captured_at, null: false
      t.string :status, null: false
      t.string :source_revision
      t.integer :duration_ms, null: false
      t.jsonb :payload, null: false, default: {}
      t.timestamps
      t.index :scheduled_on, unique: true
    end
  end
end
