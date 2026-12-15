class ApplicationJob < ActiveJob::Base
  TRACKED_REFRESH_JOBS = %w[RefreshWebpageJob AddWebpagesJob RefreshPreprocessingStatementJob
    CoordinatedResourceListRefreshJob StrictPairingVerificationJob StoredEventLifecycleJob RefreshOnlyWebpagesJob].freeze
  attr_accessor :refresh_cycle_id, :pacing_retry_keys, :refresh_task_issue
  before_enqueue do
    self.refresh_cycle_id ||= Distillator::Pacing::Context.current&.cycle_id if self.class.name.in?(TRACKED_REFRESH_JOBS)
    Distillator::RefreshTask.register!(self) if refresh_cycle_id
  end
  after_enqueue do |job|
    raise Distillator::RefreshCycle::RefreshFailed, "Queue did not accept refresh work" if refresh_cycle_id && !job.successfully_enqueued?
  end

  around_perform do |job, perform|
    Distillator::Pacing::Context.with_job(job) do
      task = Distillator::RefreshTask.find_by(active_job_id: job.job_id) if refresh_cycle_id
      raise Distillator::RefreshCycle::RefreshFailed, "Refresh task registration is missing" if refresh_cycle_id && !task
      operation = lambda do
        deferred_rows = Distillator::FetchDeferredJob.where(active_job_id: job.job_id)
        next if deferred_rows.where(status: "cancelled").exists?
        if task
          admitted = task.cycle.with_lock do
            next false unless task.cycle.scheduled_work_allowed? && !task.reload.status.in?(Distillator::RefreshTask::COMPLETED + ["cancelled"])
            task.update!(status: "running")
            true
          end
          next unless admitted
        end
        deferred_rows.where.not(status: "cancelled").update_all(status: "running", updated_at: Time.current)
        begin
          self.refresh_task_issue = nil
          perform.call
          raise Distillator::Pacing::Context.current.deferral if Distillator::Pacing::Context.current.deferral
          deferred_rows.where.not(status: "cancelled").update_all(status: "completed", updated_at: Time.current)
          if refresh_task_issue
            task&.finish!("completed_with_issues", error: refresh_task_issue)
          else
            task&.finish!("succeeded")
          end
          begin
            Distillator::FetchPacingReceipt.where(active_job_id: job.job_id).update_all(completed_at: Time.current)
          rescue StandardError => error
            Rails.logger.warn(event: "pacing.receipt_cleanup_deferred", error_class: error.class.name)
          end
        rescue StandardError => error
          task&.finish!("failed", error: error)
          raise
        end
      end
      task ? task.with_execution_lock(&operation) : operation.call
    end
  end

  rescue_from Distillator::Pacing::Deferred do |error|
    operation = lambda do
      self.pacing_retry_keys = (Array(pacing_retry_keys) + [error.request_key]).compact.uniq
      record = Distillator::FetchDeferredJob.record!(self, error)
      task = Distillator::RefreshTask.find_by(active_job_id: job_id) if refresh_cycle_id
      task&.finish!(record.status == "waiting" ? "deferred" : "suspended", error: error, retry_at: record.retry_at)
      retry_job(wait_until: record.retry_at + rand * 0.5) if record.status == "waiting"
    end
    if refresh_cycle_id
      cycle = Distillator::RefreshCycle.find(refresh_cycle_id)
      cycle.with_lock { operation.call if cycle.scheduled_work_allowed? }
    elsif is_a?(RefreshPreprocessingStatementJob)
      # A standalone deferred preprocessing job may have been cancelled
      # between rolling back the DSL and recording its pacing retry.
      Preprocessing::Activity.with_queued_run(*arguments, &operation)
    else
      operation.call
    end
  end

  def serialize
    super.merge("distillator_refresh_cycle_id" => refresh_cycle_id, "pacing_retry_keys" => pacing_retry_keys)
  end

  def deserialize(data)
    super
    self.refresh_cycle_id = data["distillator_refresh_cycle_id"]
    self.pacing_retry_keys = data["pacing_retry_keys"]
  end
end
