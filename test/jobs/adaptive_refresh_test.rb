require "test_helper"

class AdaptiveRefreshTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @old_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @site = websites(:one)
    @cycle = Distillator::RefreshCycle.create!(website: @site, root_url: "https://condenser.example", status: "running", queue_completed_at: Time.current)
    @page = webpages(:one)
    @job = RefreshWebpageJob.new(@page.id, { "force_scrape" => true }, nil)
    @job.refresh_cycle_id = @cycle.id
    clear_enqueued_jobs
  end
  teardown do
    clear_enqueued_jobs
    clear_performed_jobs
    ActiveJob::Base.queue_adapter = @old_adapter
  end

  test "pacing retry preserves original arguments, refresh context, and failed URL retry key without completing work" do
    @job.enqueue
    clear_enqueued_jobs
    deadline = 2.minutes.from_now
    error = Distillator::Pacing::Deferred.new(reason: "throttled", retry_at: deadline, request_key: "original-request-digest")
    Distillator::RefreshRunner.stubs(:call).raises(error)
    @job.perform_now
    task = @cycle.tasks.find_by!(active_job_id: @job.job_id)
    assert_equal "deferred", task.status
    refute_equal "ready", @cycle.reload.status
    assert_no_enqueued_jobs only: ExportToArtsdataJob
    row = Distillator::FetchDeferredJob.find_by!(active_job_id: @job.job_id)
    assert_equal "waiting", row.status
    retry_payload = enqueued_jobs.find { |item| item[:job] == RefreshWebpageJob }
    assert retry_payload
    restored = ActiveJob::Base.deserialize(retry_payload)
    assert_equal @job.job_id, restored.job_id
    assert_equal @cycle.id, restored.refresh_cycle_id
    assert_equal @job.serialize["arguments"], restored.serialize["arguments"]
    assert_equal ["original-request-digest"], restored.pacing_retry_keys
    assert_equal ["original-request-digest"], task.reload.job_payload["pacing_retry_keys"]
    assert_nil Distillator::Pacing::Context.current
  end

  test "suspension waits for operator review without enqueueing an automatic retry" do
    @job.enqueue
    clear_enqueued_jobs
    Distillator::RefreshRunner.stubs(:call).raises(Distillator::Pacing::Deferred.new(reason: "forbidden"))
    @job.perform_now
    assert_equal "blocked", @cycle.reload.status
    assert_equal "suspended", @cycle.tasks.first.status
    assert_no_enqueued_jobs
  end

  test "publication waits beyond 45 minutes and includes descendants queued after root work" do
    @job.arguments[1] = "resource_list"
    @job.enqueue
    Distillator::RefreshRunner.stubs(:call).returns([])
    Distillator::WebpageRemovalCandidate.stubs(:call).returns(stub(delete?: false))
    @job.perform_now
    assert_equal "succeeded", @cycle.tasks.find_by!(active_job_id: @job.job_id).status
    child = @cycle.tasks.where(job_class: "AddWebpagesJob").first
    assert child
    travel 2.hours do
      @cycle.reconcile!
      assert_no_enqueued_jobs only: ExportToArtsdataJob
      child.finish!("succeeded")
      assert_equal "ready", @cycle.reload.status
      assert_enqueued_with(job: ExportToArtsdataJob, args: [@site.seedurl, @cycle.root_url, @cycle.id])
    end
  end

  test "failed refresh blocks publication and can be requeued after review" do
    @job.enqueue
    Distillator::RefreshRunner.stubs(:call).raises(RuntimeError, "Extraction failed")
    assert_raises(RuntimeError) { @job.perform_now }
    task = @cycle.tasks.first
    assert_equal "failed", task.status
    assert_equal "blocked", @cycle.reload.status
    clear_enqueued_jobs
    task.retry_after_review!
    assert_equal "queued", task.reload.status
    assert_enqueued_with(job: RefreshWebpageJob)
    assert_no_enqueued_jobs only: ExportToArtsdataJob
  end

  test "partially queued roots never publish even if known tasks have finished" do
    @cycle.update!(status: "blocked", queue_completed_at: nil)
    @cycle.reconcile!
    assert_equal "blocked", @cycle.reload.status
    assert_no_enqueued_jobs only: ExportToArtsdataJob
  end

  test "duplicate task delivery skips completed refresh and export claim is atomic" do
    @job.enqueue
    Distillator::RefreshRunner.expects(:call).once.returns([])
    Distillator::WebpageRemovalCandidate.stubs(:call).returns(stub(delete?: false))
    2.times { @job.perform_now }
    assert_equal "ready", @cycle.reload.status
    ExportGraphToDatabus.expects(:export_events).once.with(@site.seedurl, @cycle.root_url, refresh_cycle_id: @cycle.id).returns(stub(code: "200"))
    2.times { ExportToArtsdataJob.perform_now(@site.seedurl, @cycle.root_url, @cycle.id) }
    assert_equal "exported", @cycle.reload.status
  end

  test "manual export cannot bypass a tracked incomplete refresh" do
    @job.enqueue
    ExportGraphToDatabus.expects(:export_events).never
    ExportToArtsdataJob.perform_now(@site.seedurl, @cycle.root_url)
    assert_equal "running", @cycle.reload.status
  end

  test "unconfirmed export result requires review" do
    @cycle.update!(status: "ready")
    ExportGraphToDatabus.stubs(:export_events).returns(stub(code: "503"))
    assert_raises(Distillator::RefreshCycle::RefreshFailed) do
      ExportToArtsdataJob.perform_now(@site.seedurl, @cycle.root_url, @cycle.id)
    end
    assert_equal "failed", @cycle.reload.status
    ExportGraphToDatabus.expects(:export_events).never
    ExportToArtsdataJob.perform_now(@site.seedurl, @cycle.root_url)
    assert_nil Distillator::RefreshCycle.schedule!(website: @site, root_url: @cycle.root_url)
  end

  test "ordinary admission deferrals cannot exhaust the adverse-network retry budget on large sites" do
    waiting = Distillator::Pacing::Deferred.new(reason: "host_cooldown", retry_at: 10.seconds.from_now)
    110.times { Distillator::FetchDeferredJob.record!(@job, waiting) }
    row = Distillator::FetchDeferredJob.find_by!(active_job_id: @job.job_id)
    assert_equal "waiting", row.status
    assert_equal 0, row.failed_fetches
    failure = Distillator::Pacing::Deferred.new(reason: "timeout", retry_at: 30.seconds.from_now)
    8.times { Distillator::FetchDeferredJob.record!(@job, failure) }
    assert_equal "suspended", row.reload.status
    assert_equal "network_failure_budget_exhausted", row.reason
  end

  test "enqueue failure leaves a registered task pending and root scheduling incomplete" do
    @cycle.destroy!
    BatchJobsController.any_instance.stubs(:refresh_upcoming_events_jobs).raises(ActiveJob::EnqueueError, "Queue unavailable")
    assert_raises(ActiveJob::EnqueueError) do
      Distillator::RefreshCycle.schedule!(website: @site, root_url: "https://condenser.example")
    end
    cycle = Distillator::RefreshCycle.find_by!(website: @site)
    assert_equal "blocked", cycle.status
    assert_nil cycle.queue_completed_at
    cycle.reconcile!
    assert_no_enqueued_jobs only: ExportToArtsdataJob
  end
end
