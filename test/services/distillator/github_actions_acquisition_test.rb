# frozen_string_literal: true

require "test_helper"

class Distillator::GithubActionsAcquisitionTest < ActiveSupport::TestCase
  include WebMock::API
  self.fixture_table_names = []
  ROOT = "https://api.github.com/repos/example/maskinonge"
  ADAPTER = Distillator::GithubActionsAcquisition

  setup do
    WebMock.reset!
    @site = Website.create!(name: "External acquisition", seedurl: "external-acquisition", default_language: "fr")
    @cycle = Distillator::RefreshCycle.create!(website: @site, root_url: "https://condenser.example", operation_kind: "refresh_only")
    @adapter = ADAPTER.new(repository: "example/maskinonge", workflow_id: 99, ref: "main", token: "test-token")
    @run = { id: 123, workflow_id: 99, event: "workflow_dispatch", repository: { full_name: "example/maskinonge" },
      head_branch: "main", run_attempt: 1, status: "completed", conclusion: "success", head_sha: "abc" }
    @bytes = "<urn:event:1> <urn:property:name> \"Example\" ."
    @document = { schema_version: 1, refresh_cycle_id: @cycle.id, provider: "github_actions", execution_id: "123:1",
      status: "completed_with_issues", started_at: "2026-12-17T22:00:00Z", finished_at: "2026-12-17T22:01:00Z",
      inventory: { received: 62, converted: 61, excluded: 1, unresolved: 0, complete: true },
      payload: { format: "turtle", file: "events.ttl", sha256: Digest::SHA256.hexdigest(@bytes), byte_size: @bytes.bytesize } }
    @artifact = { id: 55, name: "distillator-result-123-1", expired: false, size_in_bytes: 500 }
  end

  teardown do
    WebMock.reset!
  end

  def dispatch
    stub_request(:post, "#{ROOT}/actions/workflows/99/dispatches")
      .with(headers: { "Authorization" => "Bearer test-token", "X-GitHub-Api-Version" => "2026-03-10" },
        body: { ref: "main", inputs: { refresh_cycle_id: @cycle.id.to_s } }.to_json)
      .to_return(status: 200, body: { workflow_run_id: 123 }.to_json)
    @adapter.dispatch!(cycle: @cycle)
  end

  def stub_run
    stub_request(:get, "#{ROOT}/actions/runs/123").to_return(status: 200, body: @run.to_json)
  end

  def stub_artifacts(rows = [@artifact], total: rows.size)
    stub_request(:get, "#{ROOT}/actions/runs/123/artifacts?per_page=100")
      .to_return(status: 200, body: { total_count: total, artifacts: rows }.to_json)
  end

  def collect(handle)
    @adapter.collect!(cycle: @cycle, handle: handle, collector: ->(artifact) {
      assert_equal 55, artifact[:id]
      { "result.json" => @document.to_json, "events.ttl" => @bytes }
    })
  end

  test "dispatch observes and records verified bytes without changing operational state" do
    ExportToArtsdataJob.expects(:perform_later).never
    before = @cycle.attributes
    handle = dispatch
    stub_run
    stub_artifacts
    receipt = collect(handle)
    assert_equal "123:1", receipt.execution_id
    assert_equal "verified", receipt.evidence["payload_verification"]
    assert_equal 61, receipt.evidence.dig("inventory", "converted")
    assert_equal "unverified", receipt.evidence.dig("validation", "status")
    assert_equal before, @cycle.reload.attributes
    assert_equal receipt.id, collect(handle).id
    assert_equal 1, @cycle.acquisition_receipts.count
    assert_empty Distillator::Publication.where(refresh_cycle_id: @cycle.id)
  end

  test "legacy or uncertain dispatch response never guesses a run" do
    request = stub_request(:post, "#{ROOT}/actions/workflows/99/dispatches").to_return(status: 204)
    assert_raises(ADAPTER::Error) { @adapter.dispatch!(cycle: @cycle) }
    assert_requested request, times: 1
  end

  test "unrelated workflow is rejected" do
    handle = dispatch
    @run[:workflow_id] = 100
    stub_run
    assert_raises(ADAPTER::Error) { @adapter.observe!(handle) }
  end

  test "running or failed workflow does not collect" do
    handle = dispatch
    @run[:status] = "in_progress"
    stub_run
    assert_raises(ADAPTER::Error) { collect(handle) }
    @run.merge!(status: "completed", conclusion: "failure")
    stub_run
    assert_raises(ADAPTER::Error) { collect(handle) }
    assert_empty @cycle.acquisition_receipts
  end

  test "expired ambiguous incomplete and previous-attempt artifacts are rejected" do
    handle = dispatch
    [[@artifact.merge(expired: true)], [@artifact, @artifact], [@artifact.merge(name: "distillator-result-123-2")]].each do |rows|
      stub_artifacts(rows)
      assert_raises(ADAPTER::Error) { @adapter.artifact!(handle, attempt: 1) }
    end
    stub_artifacts([@artifact], total: 101)
    assert_raises(ADAPTER::Error) { @adapter.artifact!(handle, attempt: 1) }
  end

  test "wrong manifest identity or bytes cannot establish a receipt" do
    handle = dispatch
    stub_run
    stub_artifacts
    @document[:execution_id] = "123:2"
    assert_raises(Distillator::AcquisitionResult::Invalid) { collect(handle) }
    @document[:execution_id] = "123:1"
    @bytes = "wrong"
    assert_raises(Distillator::AcquisitionResult::Invalid) { collect(handle) }
    assert_empty @cycle.acquisition_receipts
  end

  test "publication cycle cannot dispatch external acquisition" do
    @cycle.stubs(:refresh_only?).returns(false)
    assert_raises(ADAPTER::Error) { @adapter.dispatch!(cycle: @cycle) }
  end

  test "rerun during collection does not certify previous attempt" do
    handle = dispatch
    stub_request(:get, "#{ROOT}/actions/runs/123").to_return(
      { status: 200, body: @run.to_json }, { status: 200, body: @run.merge(run_attempt: 2).to_json })
    stub_artifacts
    assert_raises(ADAPTER::Error) { collect(handle) }
    assert_empty @cycle.acquisition_receipts
  end
end
