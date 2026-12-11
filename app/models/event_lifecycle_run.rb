class EventLifecycleRun < ApplicationRecord
  ACTIVE = %w[queued running waiting enqueue_failed].freeze
  STATUSES = (ACTIVE + %w[completed failed stale batch_limit no_progress]).freeze
  belongs_to :website
  has_many :decisions, class_name: "EventLifecycleDecision", dependent: :delete_all
  validates :mode, inclusion: { in: %w[dry_run apply] }
  validates :status, inclusion: { in: STATUSES }
  validates :kind, inclusion: { in: %w[stored_pages refresh_guard] }
  validates :configuration_digest, :reference_time, presence: true
  scope :active, -> { where(status: ACTIVE) }

  def total
    Array(inputs["webpages"]).size
  end

  def finished?
    !status.in?(ACTIVE)
  end
end
