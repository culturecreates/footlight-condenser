# frozen_string_literal: true

require "test_helper"

class Distillator::GithubAcquisitionExecutionTest < ActiveSupport::TestCase
  self.fixture_table_names = []
  # Dispatch must commit before HTTP. These tests deliberately exercise real
  # commits, using isolated records and explicit cleanup.
  self.use_transactional_tests = false
  SERVICE = Distillator::GithubAcquisitionExecution

  setup do
    @site = Website.create!(name: "Execution test", seedurl: "execution-test-#{SecureRandom.hex(8)}", default_language: "en")
    @cycle = Distillator::RefreshCycle.create!(website: @site, root_url: "https://condenser.example", operation_kind: "refresh_only")
    @adapter = mock("github adapter")
    Distillator::GithubActionsAcquisition.stubs(:new).returns(@adapter)
    @service = SERVICE.new(repository: "example/maskinonge", workflow_id: 99, ref: "main", token: "test")
    @handle = Distillator::GithubActionsAcquisition::Handle.new(cycle_id: @cycle.id, repository: "example/maskinonge",
      workflow_id: 99, ref: "main", run_id: 123)
    @run = { run_id: 123, attempt: 1, status: "completed", conclusion: "success", head_sha: "abc" }
  end

  teardown do
    if @cycle
      Distillator::AcquisitionExecution.where(original_cycle_id: @cycle.id).delete_all
      Distillator::AcquisitionReceipt.where(original_cycle_id: @cycle.id).delete_all
      @cycle.destroy! if @cycle.persisted?
    end
    @site.destroy! if @site&.persisted?
  end

  def dispatch
    @adapter.expects(:dispatch!).once.with do |**arguments|
      row = Distillator::AcquisitionExecution.find_by!(original_cycle_id: @cycle.id)
      assert_equal "dispatching", row.status
      refute Distillator::AcquisitionExecution.connection.transaction_open?
      arguments[:cycle].id == @cycle.id
    end.returns(@handle)
    @service.dispatch!(cycle: @cycle)
  end

  test "committed dispatch identity survives service reconstruction without reposting" do
    execution = dispatch
    service = SERVICE.new(repository: "example/maskinonge", workflow_id: 99, ref: "main", token: "test")
    assert_equal execution.id, service.dispatch!(cycle: @cycle).id
    assert_equal 123, execution.reload.handle.run_id
    assert_equal "dispatched", execution.status
    assert_equal "building", @cycle.reload.status
  end

  test "lost dispatch response blocks retry" do
    @adapter.expects(:dispatch!).once.raises(Distillator::GithubActionsAcquisition::Error)
    assert_raises(Distillator::GithubActionsAcquisition::Error) { @service.dispatch!(cycle: @cycle) }
    assert_equal "dispatch_uncertain", @cycle.acquisition_execution.status
    assert_raises(SERVICE::Error) { @service.dispatch!(cycle: @cycle) }
  end

  test "interrupted reservation blocks retry after restart" do
    Distillator::AcquisitionExecution.create!(refresh_cycle: @cycle, original_cycle_id: @cycle.id,
      repository: "example/maskinonge", workflow_id: 99, ref: "main", status: "dispatching")
    @adapter.expects(:dispatch!).never
    assert_raises(SERVICE::Error) { @service.dispatch!(cycle: @cycle) }
  end

  test "cannot dispatch inside a rollback-capable transaction" do
    @adapter.expects(:dispatch!).never
    Distillator::AcquisitionExecution.transaction do
      assert_raises(SERVICE::Error) { @service.dispatch!(cycle: @cycle) }
    end
    assert_nil @cycle.acquisition_execution
  end

  test "remote success awaits a verified result and remote failure stays separate" do
    execution = dispatch
    @adapter.expects(:observe!).twice.returns(@run, @run.merge(attempt: 2, conclusion: "failure"))
    assert_equal "awaiting_result", @service.poll!(execution).status
    assert_equal "failed", @service.poll!(execution).status
    assert_equal 2, execution.run_attempt
    assert_empty @cycle.acquisition_receipts
  end

  test "obsolete remote observations cannot regress a newer attempt" do
    execution = dispatch
    @adapter.expects(:observe!).twice.returns(@run.merge(attempt: 2), @run)
    @service.poll!(execution)
    @service.poll!(execution)
    assert_equal 2, execution.run_attempt
    assert_equal "awaiting_result", execution.status
  end

  test "cancelled cycle or changed configuration cannot collect" do
    execution = dispatch
    other = SERVICE.new(repository: "example/other", workflow_id: 99, ref: "main", token: "test")
    assert_raises(SERVICE::Error) { other.poll!(execution) }
    @cycle.update!(status: "cancelled")
    assert_raises(SERVICE::Error) { @service.collect!(execution) }
  end

  test "successful collection links the exact receipt without publishing" do
    execution = dispatch
    bytes = "example"
    document = { schema_version: 1, refresh_cycle_id: @cycle.id, provider: "github_actions", execution_id: "123:1",
      status: "completed", started_at: "2026-12-17T22:00:00Z", finished_at: "2026-12-17T22:01:00Z",
      inventory: { received: 1, converted: 1, excluded: 0, unresolved: 0, complete: nil },
      payload: { format: "turtle", file: "events.ttl", sha256: Digest::SHA256.hexdigest(bytes), byte_size: bytes.bytesize } }
    receipt = Distillator::AcquisitionReceipt.record!(cycle: @cycle, provider: "github_actions",
      execution_id: "123:1", document: document, payload_bytes: bytes)
    @adapter.expects(:observe!).twice.returns(@run)
    @adapter.expects(:collect!).once.returns(receipt)
    ExportToArtsdataJob.expects(:perform_later).never
    assert_equal receipt, @service.collect!(execution)
    assert_equal "collected", execution.reload.status
    assert_equal receipt.id, execution.acquisition_receipt_id
    assert_equal "collected", @service.poll!(execution).status
    assert_empty Distillator::Publication.where(refresh_cycle_id: @cycle.id)
  end
end
