# frozen_string_literal: true

module Distillator
  # Retained metadata only. Recording evidence never changes cycle status,
  # scheduling, saved Statements or authorization to publish.
  class AcquisitionReceipt < ApplicationRecord
    self.table_name = "distillator_acquisition_receipts"
    Conflict = Class.new(ArgumentError)
    belongs_to :refresh_cycle, class_name: "Distillator::RefreshCycle", optional: true
    attr_readonly :original_cycle_id, :provider, :execution_id, :result_evidence
    validates :original_cycle_id, :provider, :execution_id, :result_evidence, presence: true
    validates :provider, inclusion: { in: AcquisitionResult::PROVIDERS }

    # The caller supplies trusted expected identities, never values extracted
    # from the incoming manifest. Transport authentication is a later layer.
    def self.record!(cycle:, provider:, execution_id:, document:, payload_bytes: nil)
      result = AcquisitionResult.new(document, refresh_cycle_id: cycle.id, provider: provider, execution_id: execution_id)
      evidence = result.evidence
      # Do not persist arbitrary provider extensions (including secrets).
      evidence["inventory"] = evidence.fetch("inventory").slice("received", "converted", "excluded", "unresolved", "complete")
      evidence["payload"] = evidence["payload"]&.slice("format", "file", "sha256", "byte_size")
      result.verify_payload!(payload_bytes) unless payload_bytes.nil?

      cycle.with_lock do
        receipt = find_by(original_cycle_id: cycle.id, provider: provider, execution_id: execution_id)
        if receipt
          raise Conflict, "Conflicting acquisition result for the same execution" unless receipt.result_evidence == evidence
        else
          receipt = create!(refresh_cycle: cycle, original_cycle_id: cycle.id, provider: provider,
            execution_id: execution_id, result_evidence: evidence)
        end
        if !payload_bytes.nil? && receipt.payload_verified_at.nil?
          receipt.update!(payload_verified_at: Time.current)
        end
        receipt
      end
    end

    def evidence
      result_evidence.deep_dup.merge("receipt_id" => id, "recorded_at" => created_at,
        "payload_verification" => payload_verified_at ? "verified" : "unverified",
        "payload_verified_at" => payload_verified_at)
    end
  end
end
