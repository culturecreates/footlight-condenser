# frozen_string_literal: true

module EventLifecycle
  # Persist the delivery reservation before enqueueing. Explicit resume can
  # recover a lost reservation; batches are independently idempotent.
  module Delivery
    def self.pending_task(run)
      return unless (cycle_id = run.inputs["refresh_cycle_id"])
      Distillator::RefreshTask.where(cycle_id: cycle_id, job_class: "StoredEventLifecycleJob").where.not(status: "succeeded")
        .where("job_payload -> 'arguments' = ?::jsonb", JSON.generate([run.id, run.batch + 1])).order(:id).last
    end

    def self.enqueue!(run, resume: false)
      job = nil
      run.with_lock(requires_new: true) do
        return false if run.finished?
        # A reserved delivery is already queued or executing. Resume must not
        # publish a duplicate; failed delivery clears its token for recovery.
        return true if run.job_id.present?
        previous = pending_task(run) if resume
        job = previous ? ActiveJob::Base.deserialize(previous.job_payload) : StoredEventLifecycleJob.new(run.id, run.batch + 1)
        job.refresh_cycle_id = run.inputs["refresh_cycle_id"]
        # Reserve the completion-aware task in the SAME transaction as the
        # delivery token. A crash before queue publication must block export.
        Distillator::RefreshTask.register!(job) if job.refresh_cycle_id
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
