# frozen_string_literal: true

class HealthRankingAuditJob < ApplicationJob
  queue_as :default

  def perform(scheduled_on = nil, reservation = nil)
    day = Date.iso8601(scheduled_on) if scheduled_on
    # All manual and daily captures share a database session lock; a process
    # crash releases it. A queued duplicate cannot create a second daily receipt.
    HealthRankingAudit.with_connection do |connection|
      key = "hashtextextended('health_ranking_audit:v1', 0)"
      acquired = HealthRankingAudit.uncached { connection.select_value("SELECT pg_try_advisory_lock(#{key})") }
      return unless acquired
      begin
        unless day && HealthRankingAudit.exists?(scheduled_on: day)
          capture(connection, day)
        end
      ensure
        HealthRankingAudit.uncached { connection.execute("SELECT pg_advisory_unlock(#{key})") }
      end
    end
  ensure
    Health::RankingAuditScheduler.release!(scheduled_on, reservation) if reservation
  end

  private

  def capture(connection, day)
    now = Time.current
    start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    begin
      payload = HealthRankingAudit.transaction(isolation: :repeatable_read) do
        connection.execute("SET TRANSACTION READ ONLY")
        Health::RankingIntegrityAudit.capture(as_of: now)
      end
      previous = HealthRankingAudit.where(status: "passed").order(id: :desc).first
      if previous && previous.payload["version"] == payload[:version]
        payload[:previous_audit_id] = previous.id
        payload[:changes] = Health::RankingIntegrityAudit.changes(previous.payload, payload)
      end
      status = payload.fetch(:violations).empty? ? "passed" : "failed"
    rescue StandardError => error
      Rails.logger.warn(event: "health.ranking_audit_incomplete", error_class: error.class.name)
      status = "incomplete"
      payload = { version: Health::RankingIntegrityAudit::VERSION, error_class: error.class.name,
        reason: "Saved evidence capture or verification did not complete." }
    end
    revision = Rails.application.config.x.development_build_identity&.dig(:revision) ||
      ENV["SOURCE_VERSION"].presence || ENV["GIT_COMMIT"].presence
    HealthRankingAudit.create!(scheduled_on: day, captured_at: now, status: status,
      source_revision: revision, duration_ms: ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - start) * 1000).round,
      payload: payload)
  end
end
