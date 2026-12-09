require "test_helper"

class Health::AcquisitionObservationTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  test "saved primary provenance and failed latest extraction remain separate" do
    page = health_event(1)
    title = page.statements.find_by!(source: @sources.fetch(@title_property))
    title.update_columns(fetch_provenance: proof(failed: true))
    report = Health::Assessment.call(website: @site)
    observation = report.dig(:acquisition_observation, :events)
    assert_equal [3, 1, 1, 1, 1, 1], observation.values_at(:selected_statements, :saved_primary_statements,
      :saved_reported_source_timestamp_statements, :latest_attempt_recorded_statements,
      :latest_failed_extraction_statements, :latest_failed_with_saved_primary_statements)
    assert_equal 1, observation[:webpages_with_failed_extraction_attempt]
    assert_equal({ "legacy" => 1 }, observation[:saved_primary_backend_statement_counts])
    assert_equal({ "unknown" => 1 }, observation[:reported_timestamp_basis_counts])
    assert_equal 0, observation[:wringer_reported_origin_success_statements]
    assert_equal 3.days.ago.iso8601(6), observation[:oldest_reported_source_timestamp]
    assert_equal "unverified", report.dig(:acquisition_observation, :current_origin_health)
    assert_equal 1, report.dig(:dimensions, "correctness", :metrics, :publishable_requirements_met)
  end

  test "failed attempt groups separate primary aborts from other outcomes without claiming current origin failure" do
    first = health_event(1)
    second = health_event(2)
    first.statements.each do |statement|
      statement.update_columns(fetch_provenance: { "attempt" => { "result" => "failed",
        "recorded_at" => Time.current.iso8601(6), "primary" => { "result" => "abort" } } })
    end
    title = second.statements.find_by!(source: @sources.fetch(@title_property))
    dates = second.statements.find_by!(source: @sources.fetch(@date_property))
    retained = proof(failed: true)
    retained["attempt"]["primary"] = { "result" => "ok" }
    title.update_columns(fetch_provenance: retained)
    dates.update_columns(fetch_provenance: proof(failed: true))
    report = Health::Assessment.call(website: @site)
    observation = report.dig(:acquisition_observation, :events)
    breakdown = observation.fetch(:failed_attempt_breakdown)
    assert_equal [3, 1, 1], breakdown.values_at(:primary_abort, :primary_ok, :other_or_unknown).map { |group| group[:statements] }
    assert_equal 5, observation[:latest_failed_extraction_statements]
    assert_equal [3, 1, 3, 1], breakdown.fetch(:primary_abort).values_at(:statements, :webpages, :sources, :current_event_identities)
    assert_equal [first.id], breakdown[:abort_webpage_examples].map { |group| group[:webpage_id] }
    assert_equal [title.source_id, dates.source_id].sort, breakdown[:other_source_examples].map { |group| group[:source_id] }.sort
    assert_equal 1, breakdown.dig(:primary_ok, :with_saved_primary)
    assert_equal 0, breakdown.dig(:primary_ok, :with_problem_status)
    assert_equal "unverified", report.dig(:acquisition_observation, :current_origin_health)
    assert_equal 2, report.dig(:dimensions, "correctness", :metrics, :publishable_requirements_met)
    baseline = Health::BaselinePayload.call(website: @site, assessment: report, settings: Health::BaselinePayload.settings(@site))
    refute baseline.dig(:acquisition, :events).key?(:failed_attempt_breakdown)
  end

  test "local cache and upstream observation clocks remain independent" do
    page = health_event(1)
    title = page.statements.find_by!(source: @sources.fetch(@title_property))
    document = Statements::FetchProvenance.document(page.url, legacy_result)
    assert_equal Time.current.iso8601(6), document[:source_fetched_at]
    assert_equal 3.days.ago.utc.iso8601(6), document[:wringer_reported_origin_success_at]
    assert_equal "distillator_cache_success", document[:source_timestamp_basis]
    retained = proof
    retained["saved"]["primary"] = document
    title.update_columns(fetch_provenance: retained)
    observation = Health::Assessment.call(website: @site).dig(:acquisition_observation, :events)
    assert_equal({ "distillator_cache_success" => 1 }, observation[:reported_timestamp_basis_counts])
    assert_equal 1, observation[:wringer_reported_origin_success_statements]
    assert_equal document[:wringer_reported_origin_success_at], observation[:oldest_wringer_reported_origin_success]
  end

  test "legacy timestamp is not qualified from failed upstream or mismatched body metadata" do
    page = health_event(1)
    failed = legacy_result
    failed[:headers]["X-Wringer-Upstream-Status"] = "403"
    assert_nil Statements::FetchProvenance.document(page.url, failed)[:wringer_reported_origin_success_at]
    preserved = legacy_result
    preserved[:wringer][:signals]["last_good_preserved_failure"] = true
    assert_nil Statements::FetchProvenance.document(page.url, preserved)[:wringer_reported_origin_success_at]
    mismatched = legacy_result
    mismatched[:wringer][:signals]["body_profile"]["backend"] = "native"
    assert_nil Statements::FetchProvenance.document(page.url, mismatched)[:wringer_reported_origin_success_at]
    missing = legacy_result
    missing[:headers].delete("X-Wringer-Last-Success-At")
    assert_nil Statements::FetchProvenance.document(page.url, missing)[:wringer_reported_origin_success_at]
    newer = legacy_result
    newer[:headers]["X-Wringer-Last-Success-At"] = 1.day.from_now.iso8601(6)
    assert_nil Statements::FetchProvenance.document(page.url, newer)[:wringer_reported_origin_success_at]
    stale = legacy_result
    stale[:headers]["X-Wringer-Last-Attempt-At"] = 1.day.ago.iso8601(6)
    assert_nil Statements::FetchProvenance.document(page.url, stale)[:wringer_reported_origin_success_at]
  end

  test "manual values and missing provenance do not certify origin availability" do
    page = health_event(1)
    page.statements.find_by!(source: @sources.fetch(@title_property)).update_columns(manual: true, fetch_provenance: proof)
    observation = Health::Assessment.call(website: @site, webpage: page).fetch(:acquisition_observation)
    assert_equal [2, 0, 0, nil], observation.fetch(:events).values_at(:selected_statements,
      :saved_primary_statements, :saved_reported_source_timestamp_statements, :oldest_reported_source_timestamp)
    refute observation.key?(:resource_lists)
    refute observation.key?(:blocked_fetches)
    assert_equal "unverified", observation[:current_origin_health]
  end

  test "ResourceList and Event provenance use separate webpage populations" do
    event = health_event(1)
    list = @site.webpages.create!(url: "https://example.org/fr/events", language: "fr",
      rdf_uri: "footlight:health-source_list", rdfs_class: RdfsClass.find_or_create_by!(name: "ResourceList"))
    list.statements.create!(source: @sources.fetch(@title_property), cache: "List", status: "ok",
      selected_individual: true, cache_refreshed: Time.current)
    list.statements.last.update_columns(fetch_provenance: proof)
    observation = Health::Assessment.call(website: @site).fetch(:acquisition_observation)
    assert_equal [1, 3, 0], observation.fetch(:events).values_at(:scope_webpages, :selected_statements, :saved_primary_statements)
    assert_equal [1, 1, 1], observation.fetch(:resource_lists).values_at(:scope_webpages, :selected_statements, :saved_primary_statements)
  end

  test "unresolved monitored blocks remain visible independently of saved readiness and other sites" do
    health_event(1)
    2.times { |i| incident("block-#{i}", @site.seedurl) }
    incident("resolved", @site.seedurl, resolved: true)
    incident("other", "other-site")
    report = Health::Assessment.call(website: @site)
    assert_equal [2, 1, "unverified"], report.dig(:acquisition_observation, :blocked_fetches)
      .values_at(:open_incidents, :distinct_recorded_urls, :current_serving_health)
    assert report[:operational_issues].any? { |issue| issue[:code] == "recorded_blocked_fetches" }
    assert_equal 1, report.dig(:dimensions, "correctness", :metrics, :publishable_requirements_met)
    assert_equal 2, MonitoringIssue.open_issues.where(seedurl: @site.seedurl).count
  end

  private

  def legacy_result
    { status: :ok, body: "<html>stored source</html>", http_code: 200,
      headers: { "X-Wringer-Upstream-Status" => "200", "X-Wringer-Last-Attempt-At" => 3.days.ago.iso8601(6),
        "X-Wringer-Last-Success-At" => 3.days.ago.iso8601(6) },
      wringer: { source_fetched_at: Time.current.iso8601(6), source_timestamp_basis: "distillator_cache_success",
        backend: "legacy", cache_hit: false, signals: { "fetch_backend" => "legacy", "body_profile" => { "backend" => "legacy" } } } }
  end

  def proof(failed: false)
    saved = { "recorded_at" => 1.day.ago.iso8601(6), "result" => "saved",
      "primary" => { "result" => "ok", "backend" => "legacy", "usage" => "cached",
        "source_fetched_at" => 3.days.ago.iso8601(6) } }
    { "saved" => saved, "attempt" => failed ? { "recorded_at" => Time.current.iso8601(6), "result" => "failed" } : saved }
  end

  def incident(key, seedurl, resolved: false)
    MonitoringIssue.create!(fingerprint: key, kind: "blocked_fetch", seedurl: seedurl, website_name: seedurl,
      url: "https://example.org/fr/event", property_name: "Source fetch", message: "HTTP 403",
      first_seen_at: 2.days.ago, last_seen_at: 1.day.ago, occurrences: 1,
      resolved_at: resolved ? Time.current : nil)
  end
end
