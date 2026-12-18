# frozen_string_literal: true

require "test_helper"

class Distillator::AcquisitionReceiptTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @website = Website.create!(name: "Acquisition receipt", seedurl: "acquisition-receipt", default_language: "en")
    @cycle = Distillator::RefreshCycle.create!(website: @website, root_url: "https://condenser.example", operation_kind: "refresh_only")
    @bytes = "<urn:event:1> <urn:property:name> \"Example\" ."
    @document = {
      "schema_version" => 1, "refresh_cycle_id" => @cycle.id, "provider" => "github_actions",
      "execution_id" => "456789:1", "status" => "completed_with_issues",
      "started_at" => "2026-12-17T22:00:00Z", "finished_at" => "2026-12-17T22:01:00Z",
      "inventory" => { "received" => 62, "converted" => 61, "excluded" => 1, "unresolved" => 0, "complete" => true },
      "payload" => { "format" => "turtle", "file" => "events.ttl",
        "sha256" => Digest::SHA256.hexdigest(@bytes), "byte_size" => @bytes.bytesize },
      "validation" => { "status" => "passed" }
    }
  end

  def record(payload_bytes: nil, execution_id: "456789:1")
    Distillator::AcquisitionReceipt.record!(cycle: @cycle, provider: "github_actions",
      execution_id: execution_id, document: @document, payload_bytes: payload_bytes)
  end

  test "retains a receipt without changing refresh or publication state" do
    ExportToArtsdataJob.expects(:perform_later).never
    before = @cycle.attributes
    receipt = record
    assert_equal before, @cycle.reload.attributes
    assert_equal receipt, @cycle.acquisition_receipts.sole
    assert_equal 61, receipt.evidence.dig("inventory", "converted")
    assert_equal "unverified", receipt.evidence.dig("validation", "status")
    assert_equal "unverified", receipt.evidence["inventory_verification"]
    assert_equal "unverified", receipt.evidence["payload_verification"]
    assert_empty Distillator::Publication.where(refresh_cycle_id: @cycle.id)
  end

  test "identical duplicate delivery reuses the receipt and may add byte verification once" do
    first = record
    second = record(payload_bytes: @bytes)
    assert_equal first.id, second.id
    assert_equal "verified", second.evidence["payload_verification"]
    assert second.payload_verified_at
    timestamp = second.payload_verified_at
    assert_equal timestamp, record.reload.payload_verified_at
    assert_equal 1, @cycle.acquisition_receipts.count
  end

  test "conflicting execution evidence cannot replace the original" do
    first = record
    @document["inventory"].merge!("received" => 63, "converted" => 62)
    assert_raises(Distillator::AcquisitionReceipt::Conflict) { record }
    assert_equal 61, first.reload.evidence.dig("inventory", "converted")
  end

  test "invalid bytes neither create nor promote a receipt" do
    assert_raises(Distillator::AcquisitionResult::Invalid) { record(payload_bytes: "wrong") }
    assert_empty @cycle.acquisition_receipts
    first = record
    assert_raises(Distillator::AcquisitionResult::Invalid) { record(payload_bytes: "wrong") }
    assert_nil first.reload.payload_verified_at
  end

  test "new run attempt has distinct evidence" do
    first = record
    @document["execution_id"] = "456789:2"
    second = record(execution_id: "456789:2")
    refute_equal first.id, second.id
    assert_equal 2, @cycle.acquisition_receipts.count
  end

  test "receipt retains original identity after cycle deletion" do
    first = record
    original_id = @cycle.id
    @cycle.destroy!
    assert_nil first.reload.refresh_cycle_id
    assert_equal original_id, first.original_cycle_id
    assert_equal original_id, first.evidence["refresh_cycle_id"]
  end

  test "unknown provider extensions are not persisted" do
    @document["inventory"]["secret"] = "do not store"
    @document["payload"]["secret"] = "do not store"
    @document["secret"] = "do not store"
    refute_includes record.result_evidence.to_json, "do not store"
  end

  test "mismatched cycle cannot create a receipt" do
    @document["refresh_cycle_id"] += 1
    assert_raises(Distillator::AcquisitionResult::Invalid) { record }
    assert_empty @cycle.acquisition_receipts
  end
end
