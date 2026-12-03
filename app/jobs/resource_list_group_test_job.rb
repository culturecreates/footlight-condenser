# frozen_string_literal: true

class ResourceListGroupTestJob < ApplicationJob
  queue_as :default

  def perform(run_id)
    claimed = nil
    run = ResourceListTestRun.find_by(id: run_id)
    return unless run
    # The marker is published only while this process owns the session lock.
    # Duplicate delivery cannot fetch again; process death releases the lock.
    run.with_execution_lock do
      now = Time.current
      claimed = ResourceListTestRun.where(id: run_id, status: "queued")
        .update_all(status: "running", started_at: now, updated_at: now,
          details: run.reload.details.merge("execution_guard" => ResourceListTestRun::EXECUTION_GUARD))
      return unless claimed == 1
      request = run.details["request"]
      dynamic = request&.fetch("dynamic_lists", nil)
      result = if dynamic
        ResourceLists::GroupTest.call(website: run.website, dynamic_lists: dynamic)
      else
        ResourceLists::GroupTest.call(website: run.website)
      end
      # Recovery or explicit failure must not be overwritten by a late result.
      ResourceListTestRun.where(id: run_id, status: "running", started_at: now).update_all(
        status: result.status, details: result.details.merge(request: request).compact,
        completed_at: Time.current, updated_at: Time.current)
    end
  rescue StandardError => error
    message = Distillator::PhantomjsRedaction.new(nil).call("#{error.class}: #{error.message}")
    ResourceListTestRun.where(id: run_id, status: "running").update_all(status: "failed",
      error_message: message.first(600), completed_at: Time.current, updated_at: Time.current) if claimed == 1
    Rails.logger.error(event: "resource_list.group_test_failed", run_id: run_id,
      error: error.class.name, message: message.first(600))
    raise unless claimed == 1
  end
end
