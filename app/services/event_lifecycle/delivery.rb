# frozen_string_literal: true

module EventLifecycle
  # Persist the delivery reservation before enqueueing. Explicit resume can
  # recover a lost reservation; batches are independently idempotent.
  module Delivery
    def self.enqueue!(run, resume: false)
      job = nil
      run.with_lock(requires_new: true) do
        return false if run.finished?
        return true if run.job_id.present? && !resume
        job = StoredEventLifecycleJob.new(run.id, run.batch + 1)
        run.update!(job_id: job.job_id, status: run.next_batch_at ? "waiting" : "queued", error_code: nil)
      end
      job.enqueue(wait_until: run.next_batch_at || Time.current)
      raise "Historical queue did not accept delivery" unless job.successfully_enqueued?
      true
    rescue StandardError => error
      if job
        EventLifecycleRun.where(id: run.id, job_id: job.job_id).update_all(status: "enqueue_failed", job_id: nil,
          error_code: error.class.name, updated_at: Time.current)
      end
      false
    end
  end
end
