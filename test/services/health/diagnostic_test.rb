require "test_helper"

class Health::DiagnosticTest < ActiveSupport::TestCase
  include HealthFixtures
  include ActiveJob::TestHelper
  self.fixture_table_names = []

  setup do
    build_health_site
    @adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @page = health_event(1)
    health_inventory([@page.url])
    clear_enqueued_jobs
  end
  teardown { ActiveJob::Base.queue_adapter = @adapter }

  def business_snapshot
    [Website, Webpage, Source, Statement, PairingReviewDecision, ResourceListRefreshRun, ResourceListTestRun,
      ResourceListExclusion, ResourceListDateEvidence].to_h { |klass| [klass.name, klass.order(:id).map(&:attributes)] }
  end

  test "diagnosis writes only its own evidence, never operational records or network effects" do
    before = business_snapshot
    Distillator::FetchService.expects(:fetch_result).never
    Distillator::FetchCacheStore.expects(:fetch).never
    HTTParty.expects(:get).never
    HTTParty.expects(:post).never
    ResourceLists::CoordinatedRefresh.expects(:call).never
    RefreshWebpageJob.expects(:perform_later).never
    ExportToArtsdataJob.expects(:perform_later).never
    run = Health::DiagnosticRequest.call(website: @site)
    assert_equal "queued", run.status
    HealthDiagnosticJob.perform_now(run.id)
    assert_equal "completed", run.reload.status
    assert_equal before, business_snapshot
    assert_equal 1, run.result["schema_version"]
    assert_equal "saved_evidence", run.result["basis"]
    assert_equal false, run.update(result: { forged: true })
    assert_match(/immutable/, run.errors.full_messages.join)
  end

  test "duplicate requests and repeated workers reuse one receipt and immutable completion" do
    first = Health::DiagnosticRequest.call(website: @site)
    second = Health::DiagnosticRequest.call(website: @site)
    assert_equal first.id, second.id
    assert_equal 1, HealthDiagnosticRun.count
    HealthDiagnosticJob.perform_now(first.id)
    result = first.reload.attributes
    HealthDiagnosticJob.perform_now(first.id)
    assert_equal result, first.reload.attributes
  end

  test "failed after completed preserves earlier results and hides sensitive error details" do
    previous = Health::DiagnosticRequest.call(website: @site)
    HealthDiagnosticJob.perform_now(previous.id)
    good = previous.reload.attributes
    run = Health::DiagnosticRequest.call(website: @site)
    Health::Assessment.expects(:call).raises(StandardError, "secret token=do-not-record")
    HealthDiagnosticJob.perform_now(run.id)
    assert_equal "failed", run.reload.status
    assert_equal "assessment_unavailable", run.error_code
    refute_includes run.attributes.to_json, "do-not-record"
    assert_equal good, previous.reload.attributes
  end

  test "a config change fails comparability without erasing the prior diagnostic" do
    run = Health::DiagnosticRequest.call(website: @site)
    @sources.fetch(@date_property).update!(algorithm_value: "xpath=//time")
    HealthDiagnosticJob.perform_now(run.id)
    assert_equal "failed", run.reload.status
    assert_equal "configuration_changed", run.error_code
    assert_empty run.result
  end

  test "an interrupted worker gets its own failure receipt and a new run" do
    old = Health::DiagnosticRequest.call(website: @site)
    old.update!(status: "running", started_at: Time.current)
    new_run = Health::DiagnosticRequest.call(website: @site)
    assert_not_equal old.id, new_run.id
    assert_equal "worker_interrupted", old.reload.error_code
    assert_equal "failed", old.status
    assert_equal "queued", new_run.status
  end

  test "scope boundaries and partial diagnostic coverage are explicit" do
    other = Website.create!(name: "Other", seedurl: "other-health")
    assert_raises(ArgumentError) { Health::DiagnosticRequest.call(website: other, webpage: @page) }
    health_event(2)
    run = Health::DiagnosticRequest.call(website: @site, limit: 1)
    HealthDiagnosticJob.perform_now(run.id)
    assert_equal [1, 2, false], run.reload.result["confidence"].values_at("inspected_webpages", "scope_webpages", "complete_sample")
    event_run = Health::DiagnosticRequest.call(website: @site, webpage: @page)
    HealthDiagnosticJob.perform_now(event_run.id)
    assert_equal "event", event_run.reload.result["scope"]
    assert_equal @page.id, event_run.webpage_id
  end
  test "an old running receipt remains running while its worker session lock is held" do
    run = Health::DiagnosticRequest.call(website: @site)
    run.update!(status: "running", started_at: 2.days.ago, updated_at: 2.days.ago)
    clear_enqueued_jobs
    connection = HealthDiagnosticRun.connection
    params = connection.raw_connection.conninfo_hash.transform_keys(&:to_s).slice("host", "port", "user", "password", "dbname", "sslmode")
    other = PG.connect(params)
    key = "hashtextextended(#{connection.quote("health_diagnostic:#{run.id}")}, 0)"
    other.exec("SELECT pg_advisory_lock(#{key})")
    before = run.reload.attributes
    assert_equal run.id, Health::DiagnosticRequest.call(website: @site).id
    assert_equal before, run.reload.attributes
    assert_enqueued_jobs 0
  ensure
    other&.close unless other&.finished?
  end

  test "a rejected enqueue records failure instead of advertising a queued diagnostic" do
    before = business_snapshot
    HealthDiagnosticJob.expects(:perform_later).returns(false)
    assert_raises(ActiveJob::EnqueueError) { Health::DiagnosticRequest.call(website: @site) }
    assert_equal "failed", HealthDiagnosticRun.last.status
    assert_equal "enqueue_failed", HealthDiagnosticRun.last.error_code
    assert_equal before, business_snapshot
  end

  test "an ambiguous dispatch error cannot replace already completed evidence" do
    HealthDiagnosticJob.expects(:perform_later).with do |id|
      HealthDiagnosticJob.perform_now(id)
      true
    end.raises(StandardError, "Provider acknowledgement lost")
    assert_raises(StandardError) { Health::DiagnosticRequest.call(website: @site) }
    run = HealthDiagnosticRun.last
    assert_equal "completed", run.status
    assert_equal 1, run.result["schema_version"]
    assert_nil run.error_code
  end

  test "diagnostic receipts do not block an explicitly deleted parent webpage" do
    run = Health::DiagnosticRequest.call(website: @site, webpage: @page)
    HealthDiagnosticJob.perform_now(run.id)
    assert_equal "completed", run.reload.status
    assert_difference "HealthDiagnosticRun.count", -1 do
      @page.destroy!
    end
    assert_not Webpage.exists?(@page.id)
  end

end
