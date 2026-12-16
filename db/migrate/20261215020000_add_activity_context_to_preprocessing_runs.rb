class AddActivityContextToPreprocessingRuns < ActiveRecord::Migration[8.0]
  def change
    add_column :preprocessing_runs, :activity_context, :jsonb, default: {}, null: false
  end
end
