# Initial observed reference, not a migration qualification or healthy reference.
# One compact immutable record per Website. Future verified/structural
# references and daily history have separate lifecycle requirements.
class HealthBaseline < ApplicationRecord
  belongs_to :website
  validates :captured_at, :completed_at, :configuration_digest, :payload_version, :payload, presence: true
  validates :website_id, uniqueness: true

  def readonly?
    persisted? || super
  end
end
