class RefreshPreprocessingStatementJob < ApplicationJob
  queue_as :default

  def perform(policy_id, run_id)
    Preprocessing::Runner.call(policy_id, run_id)
    if refresh_cycle_id && PreprocessingRun.find(run_id).status != "succeeded"
      raise Distillator::RefreshCycle::RefreshFailed, "Preprocessing refresh was not completed successfully"
    end
  end
end
