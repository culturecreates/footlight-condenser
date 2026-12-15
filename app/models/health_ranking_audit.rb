class HealthRankingAudit < ApplicationRecord
  TIME_ZONE = "America/Toronto".freeze
  validates :captured_at, :duration_ms, presence: true
  validates :status, inclusion: { in: %w[passed failed incomplete] }

  def self.today
    Time.current.in_time_zone(TIME_ZONE).to_date
  end
end
