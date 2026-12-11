class EntityReviewOperation < ApplicationRecord
  belongs_to :website, optional: true
  belongs_to :statement, optional: true
  validates :request_key, :kind, :input_digest, presence: true
end
