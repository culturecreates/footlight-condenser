require "test_helper"

class HealthControllerTest < ActionDispatch::IntegrationTest
  include HealthFixtures
  include ActiveJob::TestHelper
  self.fixture_table_names = []
  setup do
    build_health_site
    @page = health_event(1)
    @adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    clear_enqueued_jobs
  end
  teardown { ActiveJob::Base.queue_adapter = @adapter }

  # View-only fixture: staging does not yet emit the later dashboard's optional
  # operational_issues field. Do not import that assessment refactor to test links.
  def operational_report
    statements = statements_path(seedurl: @site.seedurl)
    other = sources_path(seedurl: @site.seedurl)
    report = Health::Assessment.call(website: @site)
    report[:next_diagnostic] = { label: "Inspect selected Event Statements", path: statements, reason: "Review extracted values." }
    report[:operational_issues] = [
      { code: "all_current_events_missing_location", state: "danger", summary: "Location values need review", path: statements },
      { code: "review_sources", state: "caution", summary: "Inspect Source configuration", path: other }
    ]
    report[:findings] = [{ sign: "danger", dimension: "correctness", reason: "Location values need review", affected: 1,
      denominator: 1, unit: "events", impact: 4, links: [{ label: "Affected Statements", path: statements }] }]
    report
  end

  test "detail Health page has no self navigation or duplicated Statement drill down" do
    report = operational_report
    Health::Assessment.stubs(:call).returns(report)
    get website_health_path(@site)
    assert_response :success
    assert_select "a[href='#{website_health_path(@site)}']", count: 0
    assert_select "#website-health [data-health-issue='all_current_events_missing_location']", count: 1
    assert_select "#website-health a[href='#{statements_path(seedurl: @site.seedurl)}']", count: 0
    assert_select "#health-findings a[href='#{statements_path(seedurl: @site.seedurl)}']", count: 1
    assert_select "#website-health .health-hazard", count: 0
  end

  test "operational Statement drill down remains on the website overview only" do
    report = operational_report
    Health::Assessment.stubs(:call).returns(report)
    statements = statements_path(seedurl: @site.seedurl)
    get website_path(@site)
    assert_response :success
    assert_select "#website-health .health-operational-issues a[href='#{statements}']", count: 1
    get website_health_path(@site)
    assert_response :success
    assert_select "#website-health [data-health-issue='all_current_events_missing_location']", count: 1
    assert_select "#website-health .health-operational-issues a[href='#{statements}']", count: 0
    assert_select "#health-findings a[href='#{statements}']", count: 1
  end

  test "detail Health preserves meaningful nonduplicate operational links" do
    report = operational_report
    Health::Assessment.stubs(:call).returns(report)
    get website_health_path(@site)
    assert_response :success
    assert_select "#website-health [data-health-issue='review_sources'] a[href='#{sources_path(seedurl: @site.seedurl)}']", count: 1
    assert_select "#website-health [data-health-issue='all_current_events_missing_location']", text: /Location values need review/
  end

  test "Event detail retains unrelated operational diagnostics without self navigation" do
    report = operational_report
    Health::Assessment.stubs(:call).returns(report)
    get webpage_health_path(@page)
    assert_response :success
    assert_select "a[href='#{webpage_health_path(@page)}']", count: 0
    assert_select "#event-health [data-health-issue='review_sources'] a[href='#{sources_path(seedurl: @site.seedurl)}']", count: 1
    assert_select "#event-health .health-operational-issues a[href='#{statements_path(seedurl: @site.seedurl)}']", count: 0
    assert_select "#health-findings a[href='#{statements_path(seedurl: @site.seedurl)}']", count: 1
  end

  test "detail Health retains the next diagnostic when no finding already links to it" do
    report = operational_report
    report[:findings] = []
    Health::Assessment.stubs(:call).returns(report)
    get website_health_path(@site)
    assert_response :success
    assert_select "#health-findings a[href='#{statements_path(seedurl: @site.seedurl)}']", count: 1
    assert_select "#website-health .health-operational-issues a[href='#{statements_path(seedurl: @site.seedurl)}']", count: 0
    assert_select "#website-health [data-health-issue='review_sources'] a[href='#{sources_path(seedurl: @site.seedurl)}']", count: 1
  end

  test "site and Event entry points expose the same five definitions with explicit scopes" do
    get website_path(@site)
    assert_response :success
    assert_select "#website-health [data-health-dimension]", count: 5
    assert_select "#website-health .health-dimensions", count: 1
    assert_select "#website-health", text: /Expected source inventory is unverified/
    get webpage_path(@page)
    assert_response :success
    assert_select "#event-health", text: /not a site-wide verdict/
    get website_health_path(@site, format: :json)
    assert_response :success
    data = response.parsed_body.fetch("assessment")
    assert_equal "website", data["scope"]
    assert_equal 5, data["dimensions"].size
    assert_equal "not_independently_checked", data.dig("confidence", "semantic_accuracy")
    get webpage_health_path(@page, format: :json)
    assert_equal "event", response.parsed_body.dig("assessment", "scope")
  end

  test "Website summary ignores missing optional VirtualLocation when physical Location is usable" do
    virtual = Property.create!(rdfs_class: @event_class, label: "VirtualLocation", uri: "http://schema.org/virtualLocation")
    source = @site.sources.create!(property: virtual, selected: true, language: "", algorithm_value: "manual=unused")
    @page.statements.create!(source: source, selected_individual: true, status: "missing", cache: "")
    @site.update_column(:distillator_mode, "active")

    get website_path(@site)
    assert_response :success
    assert_select "#website-statement-attention", count: 0
    assert_select "#website-health [data-health-dimension='correctness']", text: /1\/1 assessed current/
    assert_not_includes response.body, "Selected statements on upcoming event pages:"

    report = Health::Assessment.call(website: @site)
    assert_equal 1, report.dig(:dimensions, "correctness", :metrics, :publishable_requirements_met)
    assert_empty report[:findings].select { |finding| finding[:code] == "missing_usable_location" }

    physical = @page.statements.find_by!(source: @sources.fetch(@location_property))
    physical.update_columns(cache: "", status: "missing")
    report = Health::Assessment.call(website: @site)
    assert_equal 0, report.dig(:dimensions, "correctness", :metrics, :publishable_requirements_met)
    assert report[:findings].any? { |finding| finding[:code] == "missing_usable_location" }

    title = @page.statements.find_by!(source: @sources.fetch(@title_property))
    title.update_columns(status: "problem")
    get website_path(@site)
    assert_response :success
    assert_select "#website-statement-attention", text: /1 problem/
  end

  test "POST records queued state before dispatch and GET never starts a diagnostic" do
    assert_no_difference ["HealthDiagnosticRun.count", "Statement.count", "Webpage.count"] do
      get website_health_path(@site)
      assert_response :success
    end
    assert_difference "HealthDiagnosticRun.count", 1 do
      post website_health_path(@site)
      assert_response :see_other
    end
    run = HealthDiagnosticRun.last
    assert_equal "queued", run.status
    assert_enqueued_with(job: HealthDiagnosticJob, args: [run.id])
    follow_redirect!
    assert_select "#website-health", text: /Queued/
    HealthDiagnosticJob.perform_now(run.id)
    get website_health_path(@site, run_id: run.id)
    assert_select "#health-diagnostic-result", text: /Completed/
  end

  test "historical results are scoped and retained when a later run fails" do
    run = Health::DiagnosticRequest.call(website: @site)
    HealthDiagnosticJob.perform_now(run.id)
    latest = Health::DiagnosticRequest.call(website: @site)
    latest.update!(status: "failed", error_code: "assessment_unavailable", completed_at: Time.current)
    get website_health_path(@site, format: :json)
    assert_equal "failed", response.parsed_body.dig("latest_diagnostic", "status")
    assert_equal run.id, response.parsed_body.dig("last_completed_diagnostic", "id")
    assert_raises(ActiveRecord::RecordNotFound) { get webpage_health_path(@page, run_id: run.id) }
    @sources.fetch(@date_property).update!(algorithm_value: "xpath=//time")
    get website_health_path(@site, run_id: run.id)
    assert_select "#health-diagnostic-result", text: /not comparable/
  end
  test "diagnostic creation retains CSRF protection" do
    previous = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    assert_raises(ActionController::InvalidAuthenticityToken) { post website_health_path(@site) }
    assert_equal 0, HealthDiagnosticRun.count
  ensure
    ActionController::Base.allow_forgery_protection = previous
  end

  test "the operator can retry queued work and recover a stopped worker from the same control" do
    post website_health_path(@site)
    run = HealthDiagnosticRun.last
    follow_redirect!
    assert_health_action "Retry queued diagnostic"
    assert_no_difference "HealthDiagnosticRun.count" do
      post website_health_path(@site)
    end
    run.update!(status: "running", started_at: Time.current)
    get website_health_path(@site)
    assert_health_action "Check worker and retry if interrupted"
    assert_difference "HealthDiagnosticRun.count", 1 do
      post website_health_path(@site)
    end
    assert_equal "worker_interrupted", run.reload.error_code
    assert_equal "queued", HealthDiagnosticRun.last.status
  end

  def assert_health_action(label)
    controls = css_select("#website-health form input[type=submit], #website-health form button")
    assert_equal 1, controls.size
    assert_equal label, (controls.first["value"] || controls.first.text).strip
    assert_nil controls.first["disabled"]
  end

end
