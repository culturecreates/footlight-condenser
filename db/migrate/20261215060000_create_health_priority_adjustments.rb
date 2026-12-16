class CreateHealthPriorityAdjustments < ActiveRecord::Migration[8.0]
  def change
    create_table :health_priority_adjustments do |t|
      t.references :website, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.string :finding_key, null: false
      t.integer :adjustment, null: false
      t.datetime :expires_at
      t.string :reason, limit: 255
      t.timestamps
      t.index [:website_id, :finding_key], unique: true, name: "idx_health_priority_adjustments_identity"
      t.check_constraint "adjustment IN (-1, 1)", name: "health_priority_adjustment_one_level"
    end
  end
end
