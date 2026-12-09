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
    assert_equal 3.days.ago.iso8601(6), observation[:oldest_reported_source_timestamp]
    assert_equal "unverified", report.dig(:acquisition_observation, :current_origin_health)
    assert_equal 1, report.dig(:dimensions, "correctness", :metrics, :publishable_requirements_met)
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
