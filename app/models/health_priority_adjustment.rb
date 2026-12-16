class HealthPriorityAdjustment < ApplicationRecord
  belongs_to :website
  validates :finding_key, presence: true, length: { maximum: 120 }, uniqueness: { scope: :website_id }
  validates :adjustment, inclusion: { in: [-1, 1] }
  validates :reason, length: { maximum: 255 }
end
