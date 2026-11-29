# frozen_string_literal: true

class ResourceListGroupTestJob < ApplicationJob
  queue_as :default

  def perform(run_id)
    run = ResourceListTestRun.find_by(id: run_id)
    return unless run && run.status == "queued"

    run.update!(status: "running", started_at: Time.current)
    result = ResourceLists::GroupTest.call(website: run.website)
    run.update!(status: result.status, details: result.details, completed_at: Time.current)
  rescue StandardError => error
    if run&.persisted?
      run.update!(status: "failed", error_message: "#{error.class}: #{error.message}".first(600),
        completed_at: Time.current)
    end
    Rails.logger.error(event: "resource_list.group_test_failed", run_id: run_id,
      error: error.class.name, message: error.message)
  end
end
