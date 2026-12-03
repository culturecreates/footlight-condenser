module Distillator
  class FetchHostProfile < ApplicationRecord
    self.table_name = "distillator_fetch_host_profiles"
    has_many :sites, class_name: "Distillator::FetchHostSite", foreign_key: :profile_id, dependent: :delete_all
    has_many :attempts, class_name: "Distillator::FetchAttempt", foreign_key: :profile_id, dependent: :delete_all
    validates :mode, inclusion: { in: %w[inherit observe enforce] }
    validates :min_delay_ms, numericality: { only_integer: true, greater_than_or_equal_to: 1000, less_than_or_equal_to: 60000 }
    validates :max_delay_ms, numericality: { only_integer: true, greater_than_or_equal_to: 1000, less_than_or_equal_to: 3600000 }
    validates :delay_ms, numericality: { only_integer: true, greater_than_or_equal_to: 1000, less_than_or_equal_to: 3600000 }
    validate do
      errors.add(:max_delay_ms, "must cover the minimum delay") if max_delay_ms < min_delay_ms
    end

    def resume_after_review!
      Pacing::Store.with_connection do |connection|
        key = "hashtextextended(#{connection.quote("distillator.fetch_pacing:#{host}")}, 0)"
        acquired = connection.select_value("SELECT pg_try_advisory_lock(#{key})")
        raise ArgumentError, "A request is still in flight" unless acquired
        begin
          connection.transaction do
            connection.select_one("SELECT id FROM #{self.class.table_name} WHERE id = #{id} FOR UPDATE")
            now = Pacing::Store.now(connection)
            connection.execute("UPDATE distillator_fetch_attempts SET status = 'reviewed', finished_at = #{connection.quote(now)} WHERE profile_id = #{id} AND status = 'running'")
            Pacing::Store.update(connection, self.class.table_name, id, suspended_at: nil, suspension_reason: nil, updated_at: now)
          end
        ensure
          connection.select_value("SELECT pg_advisory_unlock(#{key})")
        end
      end
      reload
    end
  end
end
