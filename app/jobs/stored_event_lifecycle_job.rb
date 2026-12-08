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
    EventLifecycle::Delivery.enqueue!(run) if run.status == "waiting"
  rescue StandardError => error
    run&.reload
    run.update!(status: "enqueue_failed", job_id: nil, error_code: error.class.name) if
      run && !run.finished? && run.batch == expected_batch - 1
    raise
  end
end
