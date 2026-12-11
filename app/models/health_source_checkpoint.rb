# Explicit retained reference to a website's own Source settings.
# Not a working-save log, executed revision or restorable DSL backup.
class HealthSourceCheckpoint < ApplicationRecord
  belongs_to :website
  validates :captured_at, :payload_version, :payload, presence: true
  validates :configuration_digest, format: { with: /\A[0-9a-f]{64}\z/ }

  def readonly?
    persisted? || super
  end
end
