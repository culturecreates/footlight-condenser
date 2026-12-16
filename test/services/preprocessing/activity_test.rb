require "test_helper"

class PreprocessingActivityTest < ActiveJob::TestCase
  include PreprocessingTestSupport
  setup { build_preprocessing_fixture }

  test "inactive owner suspends scheduled policies without deleting schedule or freshness evidence" do
    Preprocessing::Monitor.call
    issue = @policy.monitoring_issues.find_by!(kind: "stale_refresh")
    original = @policy.attributes.slice("enabled", "next_due_at", "interval_hours", "last_success_at", "last_error")
    @website.update!(operational_status: "inactive")
    assert_no_enqueued_jobs(only: RefreshPreprocessingStatementJob) { Preprocessing::Dispatcher.call }
    assert_empty @policy.runs
    assert_equal original, @policy.reload.attributes.slice(*original.keys)
    assert_nil issue.reload.resolved_at
  end

  test "explicit manual preprocessing remains possible while inactive without scheduling publication" do
    @website.update!(operational_status: "inactive")
    run = Preprocessing::Dispatcher.dispatch(@policy, force: true)
    assert_equal true, run.activity_context.fetch("manual")
    Preprocessing::Runner.call(@policy.id, run.id)
    assert_equal "succeeded", run.reload.status
    assert_equal "mapped value", @target.reload.cache
    assert_equal "inactive", @website.reload.operational_status
    assert_no_enqueued_jobs only: ExportToArtsdataJob
  end

  test "inactive refresh-only grants only its own effective Website explicit preprocessing work" do
    @website.update!(operational_status: "inactive")
    cycle = Distillator::RefreshCycle.create!(website: @website, root_url: "https://condenser.example",
      operation_kind: "refresh_only", refresh_stage: "webpages", status: "running", queue_completed_at: Time.current)
    run = nil
    Distillator::Pacing::Context.with_cycle(cycle.id) do
      assert_nil Preprocessing::Dispatcher.dispatch(@policy)
      run = Preprocessing::Dispatcher.dispatch(@policy, force: true)
    end
    assert_equal cycle.id, run.activity_context.fetch("refresh_only_cycle_id")
    refute run.activity_context.fetch("manual")
    assert_equal cycle.id, cycle.tasks.sole.cycle_id
    job = ActiveJob::Base.deserialize(enqueued_jobs.find { |entry| entry[:job] == RefreshPreprocessingStatementJob })
    job.perform_now
    assert_equal "succeeded", run.reload.status
    assert_equal "completed_without_publication", cycle.reload.status
    assert_no_enqueued_jobs only: ExportToArtsdataJob
  end

  test "queued autonomous run and pacing retry cannot revive after activity transitions" do
    run = queued_preprocessing_run
    job = RefreshPreprocessingStatementJob.new(@policy.id, run.id)
    row = Distillator::FetchDeferredJob.record!(job,
      Distillator::Pacing::Deferred.new(reason: "host_cooldown", retry_at: 1.minute.from_now))
    @website.update!(operational_status: "inactive")
    assert_equal "cancelled", run.reload.status
    assert_equal "cancelled", row.reload.status
    assert_nil @policy.reload.active_run_id
    @website.update!(operational_status: "active")
    helper = mock
    helper.expects(:refresh_statement_helper).never
    Preprocessing::Runner.call(@policy.id, run.id, helper: helper)
    job.perform_now
    assert_equal "cancelled", row.reload.status
    assert_raises(ArgumentError) { row.restart! }
    assert_equal "old value", @target.reload.cache
    assert_not_nil Preprocessing::Dispatcher.dispatch(@policy)
  end

  test "legacy queued autonomous run is refused on inactive Website before DSL execution" do
    @website.update!(operational_status: "inactive")
    run = @policy.runs.create!(status: "queued", configuration_digest: @policy.configuration_digest)
    @policy.update!(active_run_id: run.id, lease_expires_at: 2.hours.from_now)
    helper = mock
    helper.expects(:refresh_statement_helper).never
    Preprocessing::Runner.call(@policy.id, run.id, helper: helper)
    assert_equal "cancelled", run.reload.status
    assert_nil @policy.reload.active_run_id
    assert_equal "old value", @target.reload.cache
  end

  test "live preprocessing lease refuses activity change without losing data" do
    run = queued_preprocessing_run
    run.update!(status: "running", started_at: Time.current)
    @policy.update!(lease_expires_at: 15.minutes.from_now)
    refute @website.update(operational_status: "inactive")
    assert_equal "active", @website.reload.operational_status
    assert_equal "running", run.reload.status
    assert_equal run.id, @policy.reload.active_run_id
    assert_equal "old value", @target.reload.cache
  end

  test "linked ResourceList uses effective discovery target rather than inactive owner" do
    target_website = websites(:one)
    @derived.update!(rdfs_class: @list.rdfs_class, discovery_target_website: target_website)
    @website.update!(operational_status: "inactive")
    run = queued_preprocessing_run
    assert_equal target_website.id, run.activity_context.fetch("website_id")
    assert_equal false, run.activity_context.fetch("manual")
    target_website.update!(operational_status: "inactive")
    assert_equal "cancelled", run.reload.status
    assert_nil Preprocessing::Dispatcher.dispatch(@policy)
    target_website.update!(operational_status: "active")
    next_run = queued_preprocessing_run
    assert_equal target_website.id, next_run.activity_context.fetch("website_id")
    @website.update!(operational_status: "active")
    assert_equal "queued", next_run.reload.status
  end

  test "QA policy is never dispatched autonomously" do
    @website.update!(test_copy_of_website: websites(:one))
    assert_no_enqueued_jobs(only: RefreshPreprocessingStatementJob) { Preprocessing::Dispatcher.call }
    assert_empty @policy.runs
    assert_not_nil Preprocessing::Dispatcher.dispatch(@policy, force: true)
  end

  test "real standalone pacing deferral remains queued until activity retires it" do
    run = queued_preprocessing_run
    clear_enqueued_jobs
    job = RefreshPreprocessingStatementJob.new(@policy.id, run.id)
    helper = mock
    ApplicationController.stubs(:helpers).returns(helper)
    helper.expects(:refresh_statement_helper).once.raises(Distillator::Pacing::Deferred.new(
      reason: "host_cooldown", retry_at: 2.minutes.from_now))
    job.perform_now
    row = Distillator::FetchDeferredJob.find_by!(active_job_id: job.job_id)
    assert_equal "waiting", row.status
    assert_equal "queued", run.reload.status
    assert_enqueued_jobs 1, only: RefreshPreprocessingStatementJob
    @website.update!(operational_status: "inactive")
    assert_equal "cancelled", row.reload.status
    assert_equal "cancelled", run.reload.status
    job.perform_now
    assert_equal "cancelled", row.reload.status
    assert_equal "old value", @target.reload.cache
  end

  test "cancelled run cannot record or restart a standalone pacing retry" do
    run = queued_preprocessing_run
    @website.update!(operational_status: "inactive")
    called = false
    Preprocessing::Activity.with_queued_run(@policy.id, run.id) { called = true }
    refute called
    job = RefreshPreprocessingStatementJob.new(@policy.id, run.id)
    row = Distillator::FetchDeferredJob.record!(job,
      Distillator::Pacing::Deferred.new(reason: "host_cooldown", retry_at: nil))
    assert_equal "suspended", row.status
    assert_raises(ArgumentError) { row.restart! }
    assert_equal "suspended", row.reload.status
  end
end
