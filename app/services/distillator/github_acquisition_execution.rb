# frozen_string_literal: true

module Distillator
  # Explicit orchestration for the experiment. No automatic scheduler or
  # publication. A reservation must be committed BEFORE the remote POST.
  class GithubAcquisitionExecution
    Error = Class.new(StandardError)

    def initialize(repository:, workflow_id:, ref:, token:)
      @repository = repository.to_s.downcase
      @workflow_id, @ref = workflow_id, ref
      @adapter = GithubActionsAcquisition.new(repository: @repository, workflow_id: workflow_id, ref: ref, token: token)
    end

    def dispatch!(cycle:, inputs: {})
      # An enclosing transaction could roll back the reservation after the
      # remote side effect. Require a top-level operational invocation.
      raise Error, "Dispatch requires committed database context" if AcquisitionExecution.connection.transaction_open?
      execution = nil
      created = false
      cycle.with_lock do
        authorize_cycle!(cycle)
        execution = AcquisitionExecution.find_by(original_cycle_id: cycle.id)
        if execution
          check_configuration!(execution)
        else
          execution = AcquisitionExecution.create!(refresh_cycle: cycle, original_cycle_id: cycle.id,
            repository: @repository, workflow_id: @workflow_id, ref: @ref, status: "dispatching")
          created = true
        end
      end
      return execution if !created && execution.run_id
      raise Error, "Dispatch outcome unresolved; do not retry" unless created

      begin
        handle = @adapter.dispatch!(cycle: cycle.reload, inputs: inputs)
        execution.update!(run_id: handle.run_id, status: "dispatched")
      rescue StandardError
        # A crash may leave dispatching instead. Both states block redispatch.
        execution.update!(status: "dispatch_uncertain") unless execution.reload.run_id
        raise
      end
      execution
    end

    def poll!(execution)
      check_configuration!(execution)
      execution.reload
      authorize_cycle!(execution.refresh_cycle)
      run = @adapter.observe!(execution.handle)
      execution.with_lock do
        apply_observation!(execution, run)
      end
      execution
    end

    def collect!(execution, collector: nil)
      poll!(execution)
      unless %w[awaiting_result collected].include?(execution.status)
        raise Error, "Execution does not have a successful remote result"
      end
      cycle = execution.refresh_cycle
      receipt = @adapter.collect!(cycle: cycle, handle: execution.handle, collector: collector)
      cycle.with_lock do
        authorize_cycle!(cycle)
        execution.with_lock do
          # Do not replace a newer observation with an older attempt.
          unless receipt.execution_id == "#{execution.run_id}:#{execution.run_attempt}"
            raise Error, "Run attempt changed; inspect and poll again"
          end
          execution.update!(acquisition_receipt: receipt, status: "collected")
        end
      end
      receipt
    end

    private

    def authorize_cycle!(cycle)
      unless cycle&.persisted? && cycle.refresh_only? && cycle.status.in?(%w[building running blocked]) &&
          cycle.queue_completed_at.nil? && !cycle.tasks.exists?
        raise Error, "Requires an open, unqueued refresh-only experimental cycle"
      end
    end

    def check_configuration!(execution)
      unless execution.repository == @repository && execution.workflow_id == @workflow_id && execution.ref == @ref
        raise Error, "Execution configuration mismatch"
      end
    end

    def apply_observation!(execution, run)
      attempt = run.fetch(:attempt)
      return if execution.run_attempt && attempt < execution.run_attempt
      same_attempt = execution.run_attempt == attempt
      # A stale nonterminal response cannot regress a terminal observation.
      return if same_attempt && execution.remote_status == "completed" && run[:status] != "completed"
      status = if run[:status] != "completed"
        "running"
      elsif run[:conclusion] != "success"
        "failed"
      elsif same_attempt && execution.status == "collected" && execution.acquisition_receipt_id
        "collected"
      else
        "awaiting_result"
      end
      execution.update!(status: status, run_attempt: attempt, remote_status: run[:status],
        remote_conclusion: run[:conclusion], head_sha: run[:head_sha], observed_at: Time.current,
        acquisition_receipt_id: same_attempt ? execution.acquisition_receipt_id : nil)
    end
  end
end
