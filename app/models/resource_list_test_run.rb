# frozen_string_literal: true

# Diagnostic evidence only. A successful test does not authorize imports,
# overwrite a Statement, or establish a Strict pairing verification snapshot.
class ResourceListTestRun < ApplicationRecord
  belongs_to :website
  STATUSES = %w[queued running passed failed].freeze
  validates :status, inclusion: { in: STATUSES }

  def self.latest_for(website)
    where(website_id: website.id).order(id: :desc).first
  end
end
