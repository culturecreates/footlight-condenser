# frozen_string_literal: true

require "test_helper"

class Distillator::AcquisitionResultTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @bytes = "<urn:event:1> <urn:property:name> \"Example\" ."
    @document = {
      "schema_version" => 1, "refresh_cycle_id" => 123, "provider" => "github_actions",
      "execution_id" => "456789:1", "status" => "completed_with_issues",
      "started_at" => "2026-12-17T22:00:00Z", "finished_at" => "2026-12-17T22:01:00Z",
      "inventory" => { "received" => 62, "converted" => 61, "excluded" => 1, "unresolved" => 0, "complete" => true },
      "payload" => { "format" => "turtle", "file" => "events.ttl",
        "sha256" => Digest::SHA256.hexdigest(@bytes), "byte_size" => @bytes.bytesize },
      "validation" => { "status" => "passed" }
    }
  end

  def result
    Distillator::AcquisitionResult.new(@document, refresh_cycle_id: 123, provider: "github_actions", execution_id: "456789:1")
  end

  test "a local exclusion does not discard the other converted records" do
    value = result
    assert value.verify_payload!(@bytes)
    assert_equal 61, value.evidence.dig("inventory", "converted")
    assert_equal 1, value.evidence.dig("inventory", "excluded")
    assert_equal "unverified", value.evidence.dig("validation", "status")
    assert_equal "unverified", value.evidence["inventory_verification"]
    assert_equal "unverified", value.evidence["payload_verification"]
  end

  test "provider claims cannot override independently supplied identity" do
    %w[refresh_cycle_id provider execution_id].each do |key|
      old = @document[key]
      @document[key] = "unrelated"
      assert_raises(Distillator::AcquisitionResult::Invalid) { result }
      @document[key] = old
    end
  end

  test "successful execution can leave inventory completeness unknown" do
    @document["status"] = "completed"
    @document["inventory"].merge!("received" => 61, "excluded" => 0, "complete" => nil)
    assert_nil result.evidence.dig("inventory", "complete")
  end

  test "unresolved records cannot be claimed as complete or disappear from accounting" do
    @document["inventory"].merge!("unresolved" => 1, "converted" => 60)
    assert_raises(Distillator::AcquisitionResult::Invalid) { result }
    @document["inventory"]["complete"] = false
    assert_equal 1, result.evidence.dig("inventory", "unresolved")
    @document["inventory"]["received"] = 63
    assert_raises(Distillator::AcquisitionResult::Invalid) { result }
  end

  test "payload verification rejects changed bytes even at the same size" do
    value = result
    assert_raises(Distillator::AcquisitionResult::Invalid) { value.verify_payload!("x" * @bytes.bytesize) }
    assert_raises(Distillator::AcquisitionResult::Invalid) { value.verify_payload!("") }
  end

  test "rejects unsafe filenames and invalid timestamp order" do
    @document["payload"]["file"] = "../events.ttl"
    assert_raises(Distillator::AcquisitionResult::Invalid) { result }
    @document["payload"]["file"] = "events.ttl"
    @document["finished_at"] = "2026-12-17T21:00:00Z"
    assert_raises(Distillator::AcquisitionResult::Invalid) { result }
  end

  test "failed execution may retain failure evidence without payload" do
    @document["status"] = "failed"
    @document["inventory"].merge!("converted" => 0, "excluded" => 0, "unresolved" => 62, "complete" => false)
    @document.delete("payload")
    assert_equal "failed", result.evidence["status"]
    assert_raises(Distillator::AcquisitionResult::Invalid) { result.verify_payload!(@bytes) }
  end

  test "the result is isolated from mutations of input and returned evidence" do
    value = result
    @document["inventory"]["converted"] = 0
    value.evidence["inventory"]["converted"] = 0
    assert_equal 61, value.evidence.dig("inventory", "converted")
  end
  test "raw JSON acquisition preserves every received record without implying RDF extraction" do
    bytes = '[{"id":1},null,{"id":1}]'
    @document["inventory"] = { "received" => 3, "converted" => 3, "excluded" => 0, "unresolved" => 0, "complete" => nil }
    @document["payload"] = { "format" => "json", "file" => "source.json",
      "sha256" => Digest::SHA256.hexdigest(bytes), "byte_size" => bytes.bytesize }
    assert result.verify_payload!(bytes)
    assert_equal "unverified", result.evidence.dig("validation", "status")
    @document["inventory"]["received"] = 4
    @document["inventory"]["converted"] = 4
    assert_raises(Distillator::AcquisitionResult::Invalid) { result.verify_payload!(bytes) }
    @document["inventory"].merge!("received" => 3, "converted" => 2, "excluded" => 1)
    assert_raises(Distillator::AcquisitionResult::Invalid) { result }
  end

  test "JSON bytes must parse as an array even with a valid checksum" do
    @document["inventory"] = { "received" => 1, "converted" => 1, "excluded" => 0, "unresolved" => 0, "complete" => nil }
    ["not JSON", '{"id":1}'].each do |bytes|
      @document["payload"] = { "format" => "json", "file" => "source.json",
        "sha256" => Digest::SHA256.hexdigest(bytes), "byte_size" => bytes.bytesize }
      assert_raises(Distillator::AcquisitionResult::Invalid) { result.verify_payload!(bytes) }
    end
  end
end
