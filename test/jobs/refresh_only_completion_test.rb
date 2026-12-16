require "test_helper"

class RefreshOnlyCompletionTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @previous_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @site = websites(:one)
    @root = "https://condenser.example"
    EventLifecycle::ScheduledMaintenance.stubs(:enqueue!)
    BatchJobsController.any_instance.expects(:refresh_upcoming_events_jobs).never
    clear_enqueued_jobs
  end

  teardown do
    clear_enqueued_jobs
    clear_performed_jobs
    ActiveJob::Base.queue_adapter = @previous_adapter
  end

  def request_cycle
    Distillator::RefreshCycle.request_refresh_only!(website: @site, root_url: @root)
  end

  def without_discovery
    BatchJobsController.any_instance.expects(:check_for_new_webpages_jobs).with(@site.seedurl, scheduled: false)
  end

  def stage_job
    ActiveJob::Base.deserialize(enqueued_jobs.find { |entry| entry[:job] == RefreshOnlyWebpagesJob })
  end

  test "discovery and descendants complete before remaining webpage roots and never authorize publication" do
    original_refresh = @site.last_refresh
    Website.any_instance.stubs(:coordinated_resource_list_refresh?).returns(true)
    ResourceLists::DynamicDiscoveryPlan.stubs(:parse).returns(stub(pages: []))
    @cycle = request_cycle
    assert_equal "discovery", @cycle.reload.refresh_stage
    assert_equal "running", @cycle.status
    assert_no_enqueued_jobs only: RefreshOnlyWebpagesJob
    job = ActiveJob::Base.deserialize(enqueued_jobs.find { |entry| entry[:job] == CoordinatedResourceListRefreshJob })
    ResourceLists::CoordinatedRefresh.expects(:call).with do |**args|
      RefreshWebpageJob.perform_later(webpages(:one).id)
      args[:website].id == @site.id
    end.returns(stub(status: "imported_with_issues"))
    job.perform_now
    child = @cycle.tasks.find_by!(job_class: "RefreshWebpageJob")
    assert_no_enqueued_jobs only: RefreshOnlyWebpagesJob
    child.finish!("succeeded")
    assert_equal "webpages", @cycle.reload.refresh_stage
    @cycle.reconcile!
    assert_enqueued_jobs 1, only: RefreshOnlyWebpagesJob
    stage_job.perform_now
    assert_equal 1, @cycle.tasks.where(job_class: "RefreshWebpageJob").count
    assert_equal "completed_without_publication", @cycle.reload.status
    assert @cycle.completed_at
    assert_nil @cycle.error_message
    assert_equal original_refresh, @site.reload.last_refresh
    assert_no_enqueued_jobs only: ExportToArtsdataJob
    ExportGraphToDatabus.expects(:export_events).never
    ExportToArtsdataJob.perform_now(@site.seedurl, @root, @cycle.id)
  end

  test "inactive manual refresh runs operational webpages and excludes archived Events and ResourceLists" do
    @site.update!(operational_status: "inactive")
    list = @site.webpages.create!(url: "https://example.org/list", rdf_uri: "footlight:refresh-only-list",
      language: "en", rdfs_class: RdfsClass.find_or_create_by!(name: "ResourceList"))
    without_discovery
    cycle = request_cycle
    assert_equal "refresh_only", cycle.operation_kind
    assert_equal "webpages", cycle.reload.refresh_stage
    stage_job.perform_now
    tasks = cycle.tasks.where(job_class: "RefreshWebpageJob")
    assert_equal [[webpages(:one).id]], tasks.pluck(:job_payload).map { |p| p.fetch("arguments") }
    refute tasks.any? { |task| task.job_payload["arguments"].include?(list.id) }
    assert_equal "running", cycle.reload.status
    tasks.sole.finish!("succeeded")
    assert_equal "completed_without_publication", cycle.reload.status
    assert_equal "inactive", @site.reload.operational_status
    assert_no_enqueued_jobs only: ExportToArtsdataJob
  end

  test "a selected failure blocks completion while a deferred task waits for actual success" do
    without_discovery
    cycle = request_cycle
    stage_job.perform_now
    task = cycle.tasks.find_by!(job_class: "RefreshWebpageJob")
    task.finish!("deferred", retry_at: 1.minute.from_now)
    assert_equal "running", cycle.reload.status
    task.finish!("failed", error: StandardError.new("selected extraction failed"))
    assert_equal "blocked", cycle.reload.status
    assert_nil cycle.completed_at
    task.retry_after_review!
    task.finish!("succeeded")
    assert_equal "completed_without_publication", cycle.reload.status
    assert_no_enqueued_jobs only: ExportToArtsdataJob
  end

  test "an outstanding publication must be retired explicitly and cannot be revived by refresh-only" do
    old = Distillator::RefreshCycle.create!(website: @site, root_url: @root, status: "blocked",
      queue_completed_at: Time.current, error_message: "historical publication failure")
    assert_raises(ArgumentError) { request_cycle }
    assert_equal "blocked", old.reload.status
    old.retire_without_publication!(actor: "QA operator", reason: "obsolete", expected_updated_at: old.updated_at)
    without_discovery
    cycle = request_cycle
    stage_job.perform_now
    cycle.tasks.find_by!(job_class: "RefreshWebpageJob").finish!("succeeded")
    assert_equal "completed_without_publication", cycle.reload.status
    old.reconcile!
    assert_equal "cancelled", old.reload.status
    assert_no_enqueued_jobs only: ExportToArtsdataJob
  end

  test "refresh-only refuses export even if an erroneous ready state and override receipt are supplied" do
    cycle = Distillator::RefreshCycle.create!(website: @site, root_url: @root, status: "ready",
      operation_kind: "refresh_only", refresh_stage: "webpages", queue_completed_at: Time.current,
      publication_authorization: { "kind" => "inactive_override" })
    refute cycle.inactive_override?
    refute cycle.claim_export!(job_id: "wrong-job")
    ExportGraphToDatabus.expects(:export_events).never
    ExportToArtsdataJob.perform_now(@site.seedurl, @root, cycle.id)
  end

  test "activity transition cancels the reserved webpage stage and stale delivery cannot revive it" do
    without_discovery
    cycle = request_cycle
    job = stage_job
    @site.update!(operational_status: "inactive")
    assert_equal "cancelled", cycle.reload.status
    assert_equal "cancelled", cycle.tasks.sole.status
    job.perform_now
    @site.update!(operational_status: "active")
    cycle.reconcile!
    assert_equal "cancelled", cycle.reload.status
    assert_equal 1, cycle.tasks.count
    assert_no_enqueued_jobs only: ExportToArtsdataJob
  end

  test "rejected stage enqueue retains an identifiable failed continuation instead of completing" do
    without_discovery
    RefreshOnlyWebpagesJob.any_instance.stubs(:enqueue).returns(false)
    cycle = request_cycle
    assert_equal "webpages", cycle.reload.refresh_stage
    assert_equal "blocked", cycle.status
    task = cycle.tasks.sole
    assert_equal "RefreshOnlyWebpagesJob", task.job_class
    assert_equal "failed", task.status
    assert_equal cycle.id, task.job_payload.fetch("distillator_refresh_cycle_id")
    assert_nil cycle.completed_at
    assert_no_enqueued_jobs only: ExportToArtsdataJob
  end

  test "publication and refresh-only cannot overlap for one Website" do
    without_discovery
    cycle = request_cycle
    Distillator::PublicationPolicy.stubs(:production_environment?).returns(true)
    assert_raises(Distillator::PublicationPolicy::Denied) do
      Distillator::RefreshCycle.request_publication!(website: @site, root_url: @root)
    end
    assert_nil Distillator::RefreshCycle.schedule!(website: @site, root_url: @root)
    assert_equal "running", cycle.reload.status
    assert_no_enqueued_jobs only: ExportToArtsdataJob
  end
end
