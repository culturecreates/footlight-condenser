require "test_helper"

class OperationalActivityTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @site = websites(:one)
    @site.update!(operational_status: "active", schedule_every_days: 1)
    @page = webpages(:one)
    clear_enqueued_jobs
  end

  teardown do
    clear_enqueued_jobs
    clear_performed_jobs
    ActiveJob::Base.queue_adapter = @adapter
  end

  def cycle_with_task
    cycle = Distillator::RefreshCycle.create!(website: @site, root_url: "https://condenser.example",
      status: "running", queue_completed_at: Time.current)
    job = RefreshWebpageJob.new(@page.id)
    job.refresh_cycle_id = cycle.id
    job.enqueue
    clear_enqueued_jobs
    [cycle, job, cycle.tasks.sole]
  end

  test "inactive schedule admission preserves schedule configuration and permits explicit internal work" do
    original = @site.attributes.slice("schedule_every_days", "schedule_time", "last_refresh", "distillator_mode")
    assert @site.refresh_scheduled?
    @site.update!(operational_status: "inactive")
    refute @site.refresh_scheduled?
    assert_nil Distillator::RefreshCycle.schedule!(website: @site, root_url: "https://condenser.example")
    assert_equal original, @site.reload.attributes.slice(*original.keys)
    assert_no_enqueued_jobs
    Distillator::RefreshRunner.expects(:call).once.returns([])
    Distillator::WebpageRemovalCandidate.stubs(:call).returns(stub(delete?: false))
    RefreshWebpageJob.perform_now(@page.id)
    assert_no_enqueued_jobs only: ExportToArtsdataJob
  end

  test "deactivation retires queued deferred and ready obligations without reviving them on reactivation" do
    cycle, job, task = cycle_with_task
    task.update!(status: "deferred", error_message: "Original diagnostic")
    deferred = Distillator::FetchDeferredJob.record!(job,
      Distillator::Pacing::Deferred.new(reason: "host_cooldown", retry_at: 1.minute.from_now))
    @site.update!(operational_status: "inactive")
    assert_equal "cancelled", cycle.reload.status
    assert_equal "cancelled", task.reload.status
    assert_equal "Original diagnostic", task.error_message
    assert_equal "cancelled", deferred.reload.status
    assert_equal "retired_for_activity_change", JSON.parse(cycle.error_message).fetch("action")
    @site.update!(operational_status: "active")
    Distillator::RefreshRunner.expects(:call).never
    ExportGraphToDatabus.expects(:export_events).never
    job.perform_now
    task.finish!("succeeded")
    cycle.reconcile!
    ExportToArtsdataJob.perform_now(@site.seedurl, cycle.root_url, cycle.id)
    assert_raises(ArgumentError) { task.retry_after_review! }
    assert_raises(ArgumentError) { deferred.restart! }
    assert_equal "cancelled", cycle.reload.status
    assert_no_enqueued_jobs
  end

  test "a previously queued export cannot publish after deactivate and reactivate" do
    cycle = Distillator::RefreshCycle.create!(website: @site, root_url: "https://condenser.example",
      status: "ready", queue_completed_at: Time.current)
    @site.update!(operational_status: "inactive")
    @site.update!(operational_status: "active")
    ExportGraphToDatabus.expects(:export_events).never
    ExportToArtsdataJob.perform_now(@site.seedurl, cycle.root_url, cycle.id)
    assert_equal "cancelled", cycle.reload.status
  end

  test "activity change refuses an in-flight publication" do
    cycle = Distillator::RefreshCycle.create!(website: @site, root_url: "https://condenser.example",
      status: "exporting", queue_completed_at: Time.current)
    refute @site.update(operational_status: "inactive")
    assert_equal "active", @site.reload.operational_status
    assert_equal "exporting", cycle.reload.status
  end

  test "activity change refuses a live task execution lease without modifying evidence" do
    cycle, _job, task = cycle_with_task
    key = "hashtextextended(#{Distillator::RefreshTask.connection.quote("distillator.refresh_task:#{task.id}")}, 0)"
    other = PG.connect(ActiveRecord::Base.connection_db_config.configuration_hash.slice(:host, :port, :database, :username)
      .transform_keys { |name| name == :username ? :user : name }.transform_keys { |name| name == :database ? :dbname : name })
    begin
      other.exec("SELECT pg_advisory_lock(#{key})")
      refute @site.update(operational_status: "inactive")
      assert_equal "active", @site.reload.operational_status
      assert_equal "running", cycle.reload.status
      assert_equal "queued", task.reload.status
    ensure
      other.close
    end
  end

  test "active target cycle can use an inactive ResourceList owner" do
    owner = websites(:two)
    owner.update!(operational_status: "inactive")
    cycle = Distillator::RefreshCycle.create!(website: @site, root_url: "https://condenser.example",
      status: "running", queue_completed_at: Time.current)
    list = owner.webpages.create!(url: "https://fixtures.example/shared-activity-list", rdf_uri: "urn:shared:activity-list",
      rdfs_class: RdfsClass.find_or_create_by!(name: "ResourceList"), language: "en", discovery_target_website: @site)
    job = RefreshWebpageJob.new(list.id, "resource_list")
    job.refresh_cycle_id = cycle.id
    job.enqueue
    assert_equal "queued", cycle.tasks.sole.status
    assert cycle.scheduled_work_allowed?
    Distillator::RefreshRunner.expects(:call).with { |**args| args[:webpage].id == list.id }.once.returns([])
    Distillator::WebpageRemovalCandidate.stubs(:call).returns(stub(delete?: false))
    job.perform_now
    assert_equal "succeeded", cycle.tasks.find_by!(active_job_id: job.job_id).status
    assert_equal "queued", cycle.tasks.find_by!(job_class: "AddWebpagesJob").status
  end

  test "inactive site cannot use the old unscoped export job" do
    @site.update!(operational_status: "inactive")
    ExportGraphToDatabus.expects(:export_events).never
    ExportToArtsdataJob.perform_now(@site.seedurl, "https://condenser.example")
  end
end
