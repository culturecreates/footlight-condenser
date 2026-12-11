class MonitoringWeeklyReport < ApplicationRecord
  TIME_ZONE = 'America/Toronto'.freeze
  validates :week_on, :captured_at, presence: true
  before_update :preserve_closed_week

  def self.current_week
    Time.current.in_time_zone(TIME_ZONE).to_date.beginning_of_week(:monday)
  end

  def closed?
    week_on < self.class.current_week
  end

  private

  def preserve_closed_week
    if week_on_in_database < self.class.current_week || will_save_change_to_week_on?
      errors.add(:base, 'Completed reporting weeks are immutable')
      throw :abort
    end
  end
end
