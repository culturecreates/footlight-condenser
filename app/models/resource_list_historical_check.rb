# frozen_string_literal: true

# Backlog-only observation. Never reuse ResourceListDateEvidence, which is
# the importer’s independently verified in-run Dates cache.
class ResourceListHistoricalCheck < ApplicationRecord
  belongs_to :website
  belongs_to :webpage

  STATUSES = %w[archived unverified unavailable].freeze
  validates :configuration_digest, :checked_at, presence: true
  validates :status, inclusion: { in: STATUSES }
end
