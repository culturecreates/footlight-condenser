# frozen_string_literal: true

module Distillator
  class AcquisitionExecution < ApplicationRecord
    self.table_name = "distillator_acquisition_executions"
    belongs_to :refresh_cycle, class_name: "Distillator::RefreshCycle", optional: true
    belongs_to :acquisition_receipt, class_name: "Distillator::AcquisitionReceipt", optional: true
    attr_readonly :original_cycle_id, :repository, :workflow_id, :ref
    validates :status, inclusion: { in: %w[dispatching dispatch_uncertain dispatched running awaiting_result collected failed] }
    validates :original_cycle_id, :repository, :workflow_id, :ref, presence: true

    def handle
      raise ArgumentError, "Dispatch identity is unresolved" unless run_id
      GithubActionsAcquisition::Handle.new(cycle_id: original_cycle_id, repository: repository,
        workflow_id: workflow_id, ref: ref, run_id: run_id).freeze
    end
  end
end
