# frozen_string_literal: true

require "test_helper"

class HistoricalBacklogSweepJobTest < ActiveSupport::TestCase
  include HealthFixtures
  include ActiveJob::TestHelper
  self.fixture_table_names = []

  setup do
    build_health_site
    @site.update_columns(seedurl: "placedesarts-com", exclude_past_events: true)
    @run = health_inventory([])
    @original_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    clear_enqueued_jobs
  end
  teardown do
    ActiveJob::Base.queue_adapter = @original_adapter
    travel_back
  end

  def batch_result(remaining:, examined: 50, archived: 20)
    ResourceLists::HistoricalBacklogSweep::Result.new(examined: examined, archived: archived,
      unverified: examined - archived, failed: 0, remaining: remaining)
  end

  test "a successful bounded batch schedules the next batch without another ResourceList fetch" do
    ResourceLists::HistoricalBacklogSweep.expects(:call).once.returns(batch_result(remaining: 500))
    assert_enqueued_with(job: HistoricalBacklogSweepJob, args: [@site.id, @run.id, 2]) do
      HistoricalBacklogSweepJob.perform_now(@site.id, @run.id)
    end
    info = @run.reload.details.fetch("historical_backlog_progress")
    assert_equal "scheduled", info["status"]
    assert_equal [1, 20, 50, 500], info.values_at("batch", "archived", "examined", "remaining_eligible")
    assert info["next_batch_at"].present?
  end

  test "each fresh batch accumulates counts and duplicate delivery is ignored" do
    ResourceLists::HistoricalBacklogSweep.expects(:call).twice
      .returns(batch_result(remaining: 60), batch_result(remaining: 0, examined: 10, archived: 4))
    HistoricalBacklogSweepJob.perform_now(@site.id, @run.id)
    HistoricalBacklogSweepJob.perform_now(@site.id, @run.id)
    HistoricalBacklogSweepJob.perform_now(@site.id, @run.id, 2)
    result = @run.reload.details.fetch("historical_backlog_progress")
    assert_equal "no_eligible", result["status"]
    assert_equal [2, 24, 60], result.values_at("batch", "archived", "examined")
  end

  test "batch limit and lack of progress never generate an unbounded chain" do
    ResourceLists::HistoricalBacklogSweep.expects(:call).once.returns(batch_result(remaining: 40))
    assert_no_enqueued_jobs do
      HistoricalBacklogSweepJob.perform_now(@site.id, @run.id, HistoricalBacklogSweepJob::MAX_BATCHES_PER_CAPTURE)
      HistoricalBacklogSweepJob.perform_now(@site.id, @run.id, HistoricalBacklogSweepJob::MAX_BATCHES_PER_CAPTURE + 1)
    end
    assert_equal "batch_limit", @run.reload.details.dig("historical_backlog_progress", "status")
    # A different completed capture may resume; this run must not regress its batch number.
  end

  test "no measurable progress stops continuation and marks the receipt for inspection" do
    ResourceLists::HistoricalBacklogSweep.expects(:call).once.returns(
      batch_result(remaining: 30, examined: 0, archived: 0))
    assert_no_enqueued_jobs { HistoricalBacklogSweepJob.perform_now(@site.id, @run.id) }
    assert_equal "no_progress", @run.reload.details.dig("historical_backlog_progress", "status")
  end

  test "a superseded capture cannot schedule more historical requests" do
    @site.resource_list_refresh_runs.create!(status: "running")
    ResourceLists::HistoricalBacklogSweep.expects(:call).returns(nil)
    assert_no_enqueued_jobs { HistoricalBacklogSweepJob.perform_now(@site.id, @run.id) }
    assert_nil @run.reload.details["historical_backlog_progress"]
  end
end
