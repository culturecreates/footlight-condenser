# frozen_string_literal: true

# Diagnostic evidence only. A successful test does not authorize imports,
# overwrite a Statement, or establish a Strict pairing verification snapshot.
class ResourceListTestRun < ApplicationRecord
  belongs_to :website
  STATUSES = %w[queued running passed failed].freeze
  EXECUTION_GUARD = "postgres_session_v1".freeze
  validates :status, inclusion: { in: STATUSES }

  def self.latest_for(website)
    where(website_id: website.id).order(id: :desc).first
  end

  # A process-death-sensitive session lock, not an expiring timestamp lease:
  # never declare a slow but executing diagnostic interrupted.
  def with_execution_lock
    self.class.with_connection do |connection|
      key = "hashtextextended(#{connection.quote("resource_list_test_run:#{id}")}, 0)"
      acquired = self.class.uncached { connection.select_value("SELECT pg_try_advisory_lock(#{key})") }
      next unless acquired
      begin
        yield
      ensure
        self.class.uncached { connection.select_value("SELECT pg_advisory_unlock(#{key})") }
      end
    end
  end

  def self.recover_interrupted!(website: nil)
    scope = where(status: "running").where("details ->> 'execution_guard' = ?", EXECUTION_GUARD)
    scope = scope.where(website_id: website.id) if website
    scope.find_each do |run|
      run.with_execution_lock do
        where(id: run.id, status: "running").update_all(status: "failed", completed_at: Time.current,
          updated_at: Time.current, error_message: "The diagnostic worker stopped before completion. Re-run the ResourceList test; partial evidence cannot authorize import.")
      end
    rescue StandardError => error
      Rails.logger.warn(event: "resource_list.diagnostic_recovery_failed", run_id: run.id, error_class: error.class.name)
    end
  end
end
