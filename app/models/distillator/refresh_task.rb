module Distillator
  class RefreshTask < ApplicationRecord
    self.table_name = "distillator_refresh_tasks"
    COMPLETED = %w[succeeded completed_with_issues].freeze
    belongs_to :cycle, class_name: "Distillator::RefreshCycle"

    def self.register!(job)
      cycle = RefreshCycle.find(job.refresh_cycle_id)
      cycle.with_lock do
        raise RefreshCycle::RefreshFailed, "Refresh cycle no longer accepts work" unless
          cycle.scheduled_work_allowed? && cycle.status.in?(%w[building running blocked])
        row = find_or_create_by!(active_job_id: job.job_id) do |row|
          row.cycle = cycle
          row.job_class = job.class.name
          row.job_payload = job.serialize
        end
        row.update!(job_payload: job.serialize)
        row
      end
    end

    def with_execution_lock
      self.class.with_connection do |connection|
        key = "hashtextextended(#{connection.quote("distillator.refresh_task:#{id}")}, 0)"
        return unless connection.select_value("SELECT pg_try_advisory_lock(#{key})")
        begin
          yield
        ensure
          connection.select_value("SELECT pg_advisory_unlock(#{key})")
        end
      end
    end

    def finish!(value, error: nil, retry_at: nil)
      if value == "completed_with_issues" && (job_class != "RefreshWebpageJob" || error.nil?)
        raise ArgumentError, "Only an identified Webpage extraction issue can complete with issues"
      end
      cycle.with_lock do
        return unless cycle.scheduled_work_allowed?
        update!(status: value, error_message: error&.message&.first(500), retry_at: retry_at,
          completed_at: COMPLETED.include?(value) ? Time.current : nil)
        cycle.reconcile!
      end
    end

    def retry_after_review!
      performed = false
      with_execution_lock do
        cycle.with_lock do
          reload
          raise ArgumentError, "Finished or unauthorized tasks cannot be retried" if status.in?(COMPLETED + ["cancelled"]) ||
            !cycle.scheduled_work_allowed? || !cycle.status.in?(%w[building blocked running])
          job = ActiveJob::Base.deserialize(job_payload)
          update!(status: "queued", error_message: nil, retry_at: nil)
          raise RefreshCycle::RefreshFailed, "Queue did not accept the task" unless job.enqueue
          performed = true
        end
      end
      raise ArgumentError, "Task is still running" unless performed
      cycle.reconcile!
    end
  end
end
