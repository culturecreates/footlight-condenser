module Health
  class DiagnosticRequest
    def self.call(website:, webpage: nil, limit: Evidence::MAX_PAGES)
      raise ArgumentError, "Invalid diagnostic limit" unless limit.is_a?(Integer) && limit.between?(1, Evidence::MAX_PAGES)
      raise ArgumentError, "Page belongs to another website" if webpage && webpage.website_id != website.id
      run = nil
      website.with_lock do
        scope = HealthDiagnosticRun.for_scope(website, webpage)
        scope.where(status: "running").each do |previous|
          # The job holds this session lock for its entire execution. Time
          # alone never marks a slow worker interrupted.
          previous.with_execution_lock do
            previous.reload.update!(status: "failed", error_code: "worker_interrupted", completed_at: Time.current) if previous.status == "running"
          end
        end
        run = scope.where(status: %w[queued running]).order(:id).first || scope.create!(
          configuration_digest: ResourceLists::DiscoveryConfiguration.digest(website),
          options: { mode: "saved_evidence", limit: limit })
      end
      if run.status == "queued"
        enqueued = HealthDiagnosticJob.perform_later(run.id)
        raise ActiveJob::EnqueueError, "Health diagnostic was not queued" unless enqueued
      end
      run
    rescue StandardError
      if run&.persisted?
        run.with_lock do
          run.update!(status: "failed", error_code: "enqueue_failed", completed_at: Time.current) if run.status == "queued"
        end
      end
      raise
    end
  end
end
