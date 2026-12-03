require "test_helper"

class ConsolidatedRefreshCompletionTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @old_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @site = websites(:one)
    @page = webpages(:one)
    Website.any_instance.stubs(:coordinated_resource_list_refresh?).returns(true)
    @cycle = Distillator::RefreshCycle.create!(website: @site, root_url: "https://condenser.example",
      status: "running", queue_completed_at: Time.current)
    clear_enqueued_jobs
  end

  teardown do
    clear_enqueued_jobs
    clear_performed_jobs
    ActiveJob::Base.queue_adapter = @old_adapter
  end

  def queue_discovery
    Distillator::Pacing::Context.with_cycle(@cycle.id) do
      CoordinatedResourceListRefreshJob.perform_later(@site.id)
    end
    ActiveJob::Base.deserialize(enqueued_jobs.find { |item| item[:job] == CoordinatedResourceListRefreshJob })
  end

  test "publication waits for coordinated discovery and its independently queued Event work" do
    job = queue_discovery
    assert_equal @cycle.id, job.refresh_cycle_id
    assert_equal "queued", @cycle.tasks.find_by!(active_job_id: job.job_id).status
    travel 2.hours do
      @cycle.reconcile!
      assert_no_enqueued_jobs only: ExportToArtsdataJob
      ResourceLists::CoordinatedRefresh.expects(:call).with do |**args|
        assert_equal @site.id, args.fetch(:website).id
        RefreshWebpageJob.perform_later(@page.id)
        true
      end.returns(stub(status: "imported_with_issues"))
      job.perform_now
      assert_equal "succeeded", @cycle.tasks.find_by!(active_job_id: job.job_id).status
      child = @cycle.tasks.find_by!(job_class: "RefreshWebpageJob")
      assert_equal "queued", child.status
      assert_no_enqueued_jobs only: ExportToArtsdataJob
      child.finish!("succeeded")
      assert_enqueued_with(job: ExportToArtsdataJob, args: [@site.seedurl, @cycle.root_url, @cycle.id])
    end
  end

  test "a returned discovery failure blocks publication without converting retained webpages to success" do
    job = queue_discovery
    ResourceLists::CoordinatedRefresh.expects(:call).returns(stub(status: "failed"))
    assert_raises(Distillator::RefreshCycle::RefreshFailed) { job.perform_now }
    assert_equal "failed", @cycle.tasks.find_by!(active_job_id: job.job_id).status
    assert_equal "blocked", @cycle.reload.status
    assert_no_enqueued_jobs only: ExportToArtsdataJob
  end

  test "a contended discovery lock queues a tracked continuation rather than completing the cycle" do
    job = queue_discovery
    clear_enqueued_jobs
    ResourceLists::CoordinatedRefresh.expects(:call).returns(nil)
    job.perform_now
    child = @cycle.tasks.where.not(active_job_id: job.job_id).sole
    assert_equal "queued", child.status
    retry_job = ActiveJob::Base.deserialize(enqueued_jobs.find { |item| item[:job] == CoordinatedResourceListRefreshJob })
    assert_equal @cycle.id, retry_job.refresh_cycle_id
    assert_equal [@site.id, nil, nil], retry_job.serialize.fetch("arguments")
    assert_no_enqueued_jobs only: ExportToArtsdataJob
  end

  test "independent strict verification is tracked without authorizing an import" do
    Distillator::Pacing::Context.with_cycle(@cycle.id) { StrictPairingVerificationJob.perform_later(@site.id) }
    assert_equal "queued", @cycle.tasks.find_by!(job_class: "StrictPairingVerificationJob").status
    @cycle.reconcile!
    assert_no_enqueued_jobs only: ExportToArtsdataJob
  end
end
