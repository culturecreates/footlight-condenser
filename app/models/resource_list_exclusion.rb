# frozen_string_literal: true

# A small URL receipt survives Event deletion. Never use migration exclusions
# for this purpose: those authorize a different, independently reviewed workflow.
class ResourceListExclusion < ApplicationRecord
  belongs_to :website
  validates :url, :language, :configuration_digest, :checked_at, :retry_at, presence: true
  validates :reason, inclusion: { in: %w[past_event] }

  def current?(digest, at: Time.current)
    configuration_digest == digest && retry_at > at && EventLifecycle::Evidence.current?(evidence, at: at)
  end
end
