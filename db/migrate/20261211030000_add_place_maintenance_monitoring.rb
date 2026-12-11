class AddPlaceMaintenanceMonitoring < ActiveRecord::Migration[8.0]
  def change
    add_column :monitoring_settings, :maintenance_threshold, :integer, null: false, default: 10
    add_column :monitoring_settings, :maintenance_notifications_enabled, :boolean, null: false, default: false
    add_column :monitoring_settings, :last_maintenance_mail_on, :date
    add_column :monitoring_settings, :maintenance_state, :jsonb, null: false, default: {}
  end
end
