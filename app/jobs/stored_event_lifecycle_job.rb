# frozen_string_literal: true

class StoredEventLifecycleJob < ApplicationJob
  queue_as :default

  def perform(run_id, expected_batch = 1)
    run = EventLifecycleRun.find_by(id: run_id)
    return unless run
    # Clear only this delivery's reservation, never the next batch's token.
    EventLifecycleRun.where(id: run.id, job_id: job_id).update_all(job_id: nil)
    EventLifecycle::StoredPageOperation.advance!(run.id, expected_batch: expected_batch)
    run.reload
    if run.status == "waiting"
      queued = EventLifecycle::Delivery.enqueue!(run)
      # This batch has committed. Its reserved child remains an export gate
      # even if the broker rejects delivery; resuming that child must not
      # leave an already completed parent permanently marked failed.
      if refresh_cycle_id && !queued && !EventLifecycle::Delivery.pending_task(run.reload)
        raise Distillator::RefreshCycle::RefreshFailed, "Historical continuation was not registered"
      end
    elsif refresh_cycle_id && run.status != "completed"
      raise Distillator::RefreshCycle::RefreshFailed, "Historical maintenance did not complete (#{run.status})"
    end
  rescue StandardError => error
    run&.reload
    run.update!(status: "enqueue_failed", job_id: nil, error_code: error.class.name) if
      run && !run.finished? && run.batch == expected_batch - 1
    raise
  end
end
