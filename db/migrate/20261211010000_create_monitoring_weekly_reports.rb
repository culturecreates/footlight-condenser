class CreateMonitoringWeeklyReports < ActiveRecord::Migration[8.0]
  def change
    create_table :monitoring_weekly_reports do |t|
      t.date :week_on, null: false
      t.datetime :captured_at, null: false
      t.jsonb :observations, null: false, default: {}
      t.timestamps
    end
    add_index :monitoring_weekly_reports, :week_on, unique: true
  end
end
