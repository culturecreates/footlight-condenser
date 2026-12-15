# frozen_string_literal: true

require "securerandom"

module Health
  class RankingAuditScheduler
    LEASE_SECONDS = 1.hour.to_i

    def self.reservation_key(day)
      "health:#{Rails.env}:#{HealthRankingAudit.connection_db_config.database}:ranking_audit:#{day}:v1"
    end

    def self.enqueue_due!
      return false unless HealthRankingAudit.table_exists?
      day = HealthRankingAudit.today.iso8601
      return false if HealthRankingAudit.exists?(scheduled_on: day)
      token = SecureRandom.hex(16)
      return false unless Sidekiq.redis { |redis| redis.set(reservation_key(day), token, nx: true, ex: LEASE_SECONDS) }
      begin
        raise "Ranking audit enqueue returned no job" unless HealthRankingAuditJob.perform_later(day, token)
        true
      rescue StandardError
        release!(day, token)
        raise
      end
    end

    def self.release!(day, token)
      return if day.blank? || token.blank?
      Sidekiq.redis do |redis|
        redis.call("EVAL", Distillator::TransitionBatchReconcileScheduler::RELEASE_IF_OWNER, 1, reservation_key(day), token)
      end
    rescue StandardError => error
      Rails.logger.warn(event: "health.ranking_audit_reservation_release_failed", error_class: error.class.name)
    end
  end
end
