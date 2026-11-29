# frozen_string_literal: true

# Evidence history is append-only. A later run never silently rewrites an earlier
# passing snapshot; import always checks its *current* inventory fingerprint.
class PairingVerificationRun < ApplicationRecord
  belongs_to :website
  validates :snapshot_digest, format: { with: /\A[0-9a-f]{64}\z/ }
  validates :status, inclusion: { in: %w[verified blocked inconclusive] }
  before_update :reject_mutation
  before_destroy :reject_mutation
  def self.latest_for(website)
    where(website_id: website.id).order(id: :desc).first
  end

  private

  def reject_mutation
    errors.add(:base, "Pairing verification history is append-only")
    throw :abort
  end
end
