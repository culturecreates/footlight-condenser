module Distillator
  class FetchDeferredJob < ApplicationRecord
    self.table_name = "distillator_fetch_deferred_jobs"

    def self.record!(job, error)
      row = find_or_initialize_by(active_job_id: job.job_id)
      row.deferrals += 1
      row.failed_fetches += 1 if error.reason.in?(%w[throttled unavailable server_error timeout network_error content_issue])
      exhausted = row.failed_fetches >= 8
      row.assign_attributes(profile_id: error.profile_id, job_class: job.class.name,
        status: error.retry_at && !exhausted ? "waiting" : "suspended",
        reason: exhausted ? "network_failure_budget_exhausted" : error.reason,
        retry_at: exhausted ? nil : error.retry_at, job_payload: job.serialize)
      row.save!
      row
    end

    def restart!
      # Cycle first, then deferred row: same ordering as cycle retirement.
      task = RefreshTask.find_by(active_job_id: active_job_id)
      if task
        task.cycle.with_lock do
          raise ArgumentError, "Scheduled refresh is no longer authorized" unless task.cycle.scheduled_work_allowed? &&
            task.cycle.status.in?(%w[building running blocked])
          restart_authorized!
        end
      elsif job_class == "RefreshPreprocessingStatementJob"
        admitted = false
        Preprocessing::Activity.with_queued_run(*job_payload.fetch("arguments")) do
          restart_authorized!
          admitted = true
        end
        raise ArgumentError, "Preprocessing run is no longer authorized" unless admitted
      else
        restart_authorized!
      end
    end

    private

    def restart_authorized!
      job = with_lock do
        raise ArgumentError, "Job is not suspended" unless status == "suspended"
        FetchPacingReceipt.where(active_job_id: active_job_id).delete_all
        value = ActiveJob::Base.deserialize(job_payload)
        update!(status: "waiting", retry_at: Time.current, deferrals: 0, failed_fetches: 0)
        value
      end
      begin
        raise RefreshCycle::RefreshFailed, "Queue did not accept restarted work" unless job.enqueue
      rescue StandardError
        update!(status: "suspended", reason: "restart_enqueue_failed")
        raise
      end
    end
  end
end
