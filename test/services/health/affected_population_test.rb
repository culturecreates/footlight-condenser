require "test_helper"

class Health::AffectedPopulationTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  test "pages enumerate the complete inspected affected Statement population without duplicates" do
    18.times { |n| health_event(n + 1).statements.update_all(cache_refreshed: 3.days.ago) }
    filters = { population: "source_update" }
    first = Health::AffectedPopulation.call(website: @site, filters: filters)
    second = Health::AffectedPopulation.call(website: @site, filters: filters.merge(population_page: "2"))
    assert_equal [54, 50, 2, true], first.values_at(:total, :page_size, :last_page, :complete_scope)
    assert_equal [50, 4], [first[:rows].size, second[:rows].size]
    assert_equal 54, (first[:rows] + second[:rows]).map { |row| row[:statement_id] }.uniq.size
    assessment = Health::Assessment.call(website: @site)
    assert_equal assessment.dig(:statement_findings, :source_update, :statements), first[:total]
    partial = Health::AffectedPopulation.call(website: @site, filters: filters, limit: 1)
    assert_equal [3, false], partial.values_at(:total, :complete_scope)
  end

  test "Statement status and attempt evidence remain distinct and partition by current required-field exposure" do
    first = health_event(1)
    old = health_event(2, dates: false)
    title = first.statements.find_by!(source: @sources.fetch(@title_property))
    old_title = old.statements.find_by!(source: @sources.fetch(@title_property))
    location = first.statements.find_by!(source: @sources.fetch(@location_property))
    dates = first.statements.find_by!(source: @sources.fetch(@date_property))
    [title, old_title].each { |row| row.update_columns(status: "problem", cache_refreshed: 3.days.ago) }
    location.update_columns(status: "missing", cache: "")
    dates.update_columns(status: "updated", fetch_provenance: { "attempt" => { "result" => "failed", "recorded_at" => Time.current.iso8601(6) } })
    title.update_columns(fetch_provenance: dates.reload.fetch_provenance)
    report = Health::Assessment.call(website: @site)
    {
      "critical_problem_status" => [title.id], "other_problem_status" => [old_title.id],
      "critical_missing_status" => [location.id], "critical_failed_with_reviewable_status" => [dates.id],
      "critical_source_update" => [title.id], "other_source_update" => [old_title.id]
    }.each do |kind, ids|
      population = Health::AffectedPopulation.call(website: @site, filters: { population: kind })
      assert_equal ids, population[:rows].pluck(:statement_id)
      assert_equal ids.size, report.dig(:statement_findings, kind.to_sym, :statements)
    end
    issues = report[:operational_issues].pluck(:code)
    assert_operator issues.index("critical_extraction_problems"), :<, issues.index("critical_failed_attempts")
    assert_operator issues.index("critical_missing_statements"), :<, issues.index("critical_failed_attempts")
    assert_operator issues.index("critical_failed_attempts"), :<, issues.index("critical_source_currency")
    assert_equal 1, report.dig(:statement_findings, :critical_missing_status, :current_identities_missing_same_requirement)
  end

  test "failed attempt populations reconcile qualification and filters with acquisition counts" do
    page = health_event(1)
    other = health_event(2)
    title = page.statements.find_by!(source: @sources.fetch(@title_property))
    dates = page.statements.find_by!(source: @sources.fetch(@date_property))
    location = page.statements.find_by!(source: @sources.fetch(@location_property))
    [[title, "abort", Time.current], [dates, "ok", Time.current], [location, nil, 1.day.from_now]].each do |statement, result, time|
      statement.update_columns(fetch_provenance: { "attempt" => { "result" => "failed", "recorded_at" => time.iso8601(6), "primary" => { "result" => result } } })
    end
    other.statements.first.update_columns(manual: true, fetch_provenance: title.reload.fetch_provenance)
    filters = { population: "failed_attempts" }
    report = Health::AffectedPopulation.call(website: @site, filters: filters)
    assert_equal 2, report[:total]
    assert_equal Health::Assessment.call(website: @site).dig(:acquisition_observation, :events, :latest_failed_extraction_statements), report[:total]
    aborts = Health::AffectedPopulation.call(website: @site, filters: filters.merge(population_attempt: "primary_abort", population_webpage_id: page.id.to_s))
    assert_equal [title.id], aborts[:rows].map { |row| row[:statement_id] }
    others = Health::AffectedPopulation.call(website: @site, filters: filters.merge(population_attempt: "non_abort", population_source_id: dates.source_id.to_s))
    assert_equal [dates.id], others[:rows].map { |row| row[:statement_id] }
    assert_equal 0, Health::AffectedPopulation.call(website: @site, filters: filters.merge(population_type: "resource_list"))[:total]
  end

  test "configured discovery URL lists match coverage and retain unverified distinct from empty" do
    page = health_event(1)
    filters = { population: "discovery_missing" }
    absent = Health::AffectedPopulation.call(website: @site, filters: filters)
    assert_nil absent[:total]
    refute absent[:verified]
    missing = "https://example.org/fr/not-acquired"
    run = health_inventory([page.url, missing])
    report = Health::AffectedPopulation.call(website: @site, filters: filters, limit: 1)
    assert_equal [1, true, true], report.values_at(:total, :verified, :complete_scope)
    assert_equal run.id, report.dig(:capture, :run_id)
    assert_equal [{ url: missing, webpage_ids: [] }], report[:rows]
    acquired = Health::AffectedPopulation.call(website: @site, filters: { population: "discovery_acquired" })
    assert_equal [{ url: page.url, webpage_ids: [page.id] }], acquired[:rows]
    assert_equal 2, Health::AffectedPopulation.call(website: @site, filters: { population: "discovery_expected" })[:total]
    travel 1.minute
    health_inventory([page.url], digest: "different")
    refute Health::AffectedPopulation.call(website: @site, filters: filters)[:verified]
  end

  test "archive discrepancy populations distinguish a mixed identity from an exclusively outside identity" do
    first = health_event(1)
    mixed = health_event(2, language: "en", rdf_uri: first.rdf_uri)
    mixed.update_columns(archive_date: 1.day.ago)
    outside = health_event(3)
    outside.update_columns(archive_date: 1.day.ago)
    all = Health::AffectedPopulation.call(website: @site, filters: { population: "current_outside_horizon" })
    only = Health::AffectedPopulation.call(website: @site, filters: { population: "current_exclusively_outside_horizon" })
    assert_equal [2, 1], [all[:total], only[:total]]
    assert_equal [outside.id], only[:rows].first[:webpages].map { |page| page[:id] }
    assert_equal [first.id, mixed.id], all[:rows].first[:webpages].map { |page| page[:id] }
  end
end
