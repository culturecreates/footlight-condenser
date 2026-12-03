class HealthDiagnosticJob < ApplicationJob
  queue_as :default

  def perform(id)
    run = HealthDiagnosticRun.find_by(id: id)
    return unless run
    run.with_execution_lock do
      run.reload
      next if run.status.in?(%w[completed failed])
      run.update!(status: "running", started_at: Time.current)
      begin
        unless ResourceLists::DiscoveryConfiguration.digest(run.website) == run.configuration_digest
          run.update!(status: "failed", error_code: "configuration_changed", completed_at: Time.current)
          next
        end
        result = Health::Assessment.call(website: run.website, webpage: run.webpage, limit: run.options.fetch("limit"))
        if ResourceLists::DiscoveryConfiguration.digest(run.website) != run.configuration_digest
          run.update!(status: "failed", error_code: "configuration_changed", completed_at: Time.current)
        else
          run.update!(status: "completed", result: result, completed_at: Time.current)
        end
      rescue StandardError => error
        # DSL, URLs and credentials must never leak through diagnostic errors.
        Rails.logger.warn(event: "health.diagnostic_failed", run_id: run.id, error_class: error.class.name)
        run.update!(status: "failed", error_code: "assessment_unavailable", completed_at: Time.current)
      end
    end
  end
end
