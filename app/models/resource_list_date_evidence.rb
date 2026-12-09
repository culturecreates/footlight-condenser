# frozen_string_literal: true

# Independently checked candidate evidence. This is never an Event Statement or
# import permission. It lets large sitemap inventories finish across job retries.
class ResourceListDateEvidence < ApplicationRecord
  MAX_AGE = 48.hours
  belongs_to :website
  validates :url, :language, :configuration_digest, :checked_at, presence: true
  validates :status, inclusion: { in: %w[dated undated unavailable] }

  def current?(digest, at: Time.current)
    configuration_digest == digest && checked_at >= at - MAX_AGE && checked_at <= at + 1.second &&
      EventLifecycle::Evidence.current?(evidence, at: at)
  end

  def result
    ResourceLists::EventDatesProbe::Result.new(status: status, dates: dates, evidence: evidence)
  end
end
