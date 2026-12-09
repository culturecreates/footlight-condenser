require "test_helper"

class Health::StatementAuditTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  test "reconciles exact Health populations and separates retained values from latest failures" do
    page = health_event(1)
    title = page.statements.find_by!(source: @sources.fetch(@title_property))
    dates = page.statements.find_by!(source: @sources.fetch(@date_property))
    location = page.statements.find_by!(source: @sources.fetch(@location_property))
    title.update_columns(fetch_provenance: {
      "saved" => { "primary" => { "result" => "ok", "source_fetched_at" => 1.day.ago.iso8601(6) } },
      "attempt" => { "result" => "failed", "recorded_at" => Time.current.iso8601(6), "primary" => { "result" => "ok" } }
    })
    title.source.update_columns(selected: false, updated_at: 1.hour.from_now)
    dates.update_columns(manual: true)
    location.update_columns(status: "problem")
    before = page.statements.order(:id).pluck(:id, :cache, :status, :cache_refreshed, :fetch_provenance)
    audit = Health::StatementAudit.call(website: @site)
    assessment = Health::Assessment.call(website: @site)
    populations = audit.fetch(:populations)
    assert_equal [3, 2, 2, 1, 1, 1], populations.values_at(:all_selected, :freshness, :acquisition, :operational,
      :excluded_from_acquisition, :excluded_from_operational).map { |p| p[:statements] }
    assert_equal assessment.dig(:dimensions, "freshness", :metrics, :selected_statements), populations.dig(:freshness, :statements)
    assert_equal assessment.dig(:dimensions, "freshness", :metrics, :source_changed_since_extraction), populations.dig(:freshness, :predates_source_update)
    observation = assessment.dig(:acquisition_observation, :events)
    assert_equal observation.values_at(:selected_statements, :latest_failed_extraction_statements, :latest_failed_with_saved_primary_statements,
      :saved_reported_source_timestamp_statements), populations.fetch(:acquisition).values_at(:statements, :failed_attempts, :failed_with_saved_primary, :timestamped_primary)
    assert_equal [1, 1, 0], populations.fetch(:acquisition).values_at(:failed_attempts, :failed_with_nonblank_cache, :failed_with_problem_status)
    assert_equal [1, 1], populations.fetch(:operational).values_at(:problem_status, :problem_without_recorded_failed_attempt)
    assert_equal 2, audit[:affected_sources].size
    assert_equal before, page.statements.order(:id).pluck(:id, :cache, :status, :cache_refreshed, :fetch_provenance)
  end

  test "invalid or future attempts do not become failures and partial scope is explicit" do
    page = health_event(1)
    health_event(2)
    page.statements.first.update_columns(fetch_provenance: { "attempt" => { "result" => "failed", "recorded_at" => 1.day.from_now.iso8601(6) } })
    audit = Health::StatementAudit.call(website: @site, limit: 1)
    assert_equal [1, 2, false], audit.values_at(:inspected_webpages, :scope_webpages, :complete_scope)
    assert_equal [3, 0, 0], audit.dig(:populations, :acquisition).values_at(:statements, :latest_attempt_recorded, :failed_attempts)
  end

  test "current and unresolved overlap remains a distinct lifecycle cohort" do
    page = health_event(1)
    page.statements.find_by!(source: @sources.fetch(@date_property)).update_columns(cache: [2.hours.ago.iso8601].to_json, status: "ok")
    audit = Health::StatementAudit.call(website: @site)
    assert_equal 3, audit.dig(:lifecycle_breakdown, "current_with_unresolved_time", :statements)
    assert_equal [[page.id]], audit[:current_with_unresolved_time].map { |row| row[:webpage_ids] }
    assert_equal false, audit[:current_with_unresolved_time].first[:in_comparable_verified_inventory]
  end
end
