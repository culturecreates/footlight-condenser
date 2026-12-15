class AddRefreshOnlyIntentToRefreshCycles < ActiveRecord::Migration[8.0]
  def change
    add_column :distillator_refresh_cycles, :operation_kind, :string, default: "publish", null: false
    add_column :distillator_refresh_cycles, :refresh_stage, :string
  end
end
