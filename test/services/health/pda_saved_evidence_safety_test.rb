require "test_helper"

# Saved evidence scenarios; no publisher, Wringer, extraction or import required.
class Health::PdaSavedEvidenceSafetyTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  test "an archive timestamp alone does not establish historical evidence" do
    page = health_event(1, dates: false)
    page.update_columns(archive_date: 1.year.ago)
    report = Health::Assessment.call(website: @site)
    assert_equal 0, report.dig(:cohorts, :confirmed_historical_resources)
    assert_equal 1, report.dig(:cohorts, :temporally_unresolved_resources)
  end

  test "past-only Dates alone do not establish historical evidence" do
    page = health_event(1)
    page.statements.find_by!(source: @sources.fetch(@date_property)).update_columns(cache: '["2025-01-01"]')
    evidence = Health::Evidence.new(website: @site)
    assert_empty evidence.historical
    assert_equal 1, evidence.unresolved.size
  end

  test "future manually selected Dates remain authoritative when the template default is off" do
    page = health_event(1)
    page.statements.find_by!(source: @sources.fetch(@date_property)).update_columns(manual: true)
    @sources.fetch(@date_property).update_columns(selected: false)
    confirm_health_history(page)
    evidence = Health::Evidence.new(website: @site)
    assert_equal 1, evidence.current.size
    assert_empty evidence.historical
    assert_equal 1, evidence.lifecycle_conflicts.size
  end

  test "invalid reviewed Dates prevent an old marker from silently excluding a page" do
    page = health_event(1)
    page.statements.find_by!(source: @sources.fetch(@date_property)).update_columns(cache: "needs review", manual: true)
    confirm_health_history(page)
    evidence = Health::Evidence.new(website: @site)
    assert_empty evidence.historical
    assert_equal [page.url], evidence.eligible_expected_urls([page.url])
  end

  test "expired historical evidence is not current exclusion authority" do
    page = health_event(1, dates: false)
    confirm_health_history(page)
    @site.resource_list_exclusions.find_by!(url: page.url).update_columns(retry_at: 1.minute.ago)
    evidence = Health::Evidence.new(website: @site)
    assert_empty evidence.historical
    assert_equal [page.url], evidence.eligible_expected_urls([page.url])
  end

  test "unknown Dates and absent inventory remain unknown rather than zero missing Events" do
    health_event(1, dates: false)
    report = Health::Assessment.call(website: @site)
    assert_nil report.dig(:saved_inventory, :missing_urls)
    assert_equal false, report.dig(:confidence, :independent_inventory)
    assert_equal 1, report.dig(:cohorts, :temporally_unresolved_resources)
  end

  test "pending identities are visible without granting combined publication authority" do
    health_event(1, pending: true)
    report = Health::Assessment.call(website: @site)
    assert_equal 1, report.dig(:cohorts, :pending_identity_pages)
    assert_equal 0, report.dig(:cohorts, :current_resolved_events)
  end

  test "repeated Website and Event assessment does not fetch enqueue or mutate saved data" do
    page = health_event(1)
    before = page.statements.order(:id).pluck(:id, :cache, :manual, :selected_individual, :updated_at)
    Distillator::FetchService.expects(:fetch_result).never
    CoordinatedResourceListRefreshJob.expects(:perform_later).never
    assert_no_difference ["Statement.count", "Webpage.count", "ResourceListRefreshRun.count", "ResourceListExclusion.count"] do
      2.times do
        Health::Assessment.call(website: @site)
        Health::Assessment.call(website: @site, webpage: page)
      end
    end
    assert_equal before, page.statements.order(:id).pluck(:id, :cache, :manual, :selected_individual, :updated_at)
  end
end
