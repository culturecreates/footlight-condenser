# frozen_string_literal: true

class ResourceListGroupTestJob < ApplicationJob
  queue_as :default

  def perform(run_id)
    # Duplicate delivery must not execute another (potentially paid) fetch.
    now = Time.current
    claimed = ResourceListTestRun.where(id: run_id, status: "queued")
      .update_all(status: "running", started_at: now, updated_at: now)
    return unless claimed == 1
    run = ResourceListTestRun.find_by(id: run_id)
    return unless run
    result = ResourceLists::GroupTest.call(website: run.website)
    run.update!(status: result.status, details: result.details, completed_at: Time.current)
  rescue StandardError => error
    message = Distillator::PhantomjsRedaction.new(nil).call("#{error.class}: #{error.message}")
    ResourceListTestRun.where(id: run_id, status: "running").update_all(status: "failed",
      error_message: message.first(600), completed_at: Time.current, updated_at: Time.current) if claimed == 1
    Rails.logger.error(event: "resource_list.group_test_failed", run_id: run_id,
      error: error.class.name, message: message.first(600))
  end
end
