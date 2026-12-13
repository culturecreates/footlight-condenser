class CreateEventReviewAssessments < ActiveRecord::Migration[8.0]
  def change
    create_table :event_review_assessments do |t|
      t.references :website, foreign_key: { on_delete: :nullify }
      t.references :statement, foreign_key: { on_delete: :nullify }
      t.uuid :request_key, null: false
      t.string :input_digest, null: false
      t.string :verdict, null: false
      t.string :reviewer, null: false
      t.text :note, null: false
      t.text :reference
      t.string :capture_assessment, null: false
      t.string :evidence_version, null: false
      t.jsonb :evidence, null: false, default: {}
      t.timestamps
    end
    add_index :event_review_assessments, [:request_key, :statement_id], unique: true, name: :index_event_reviews_on_request_and_statement
  end
end
