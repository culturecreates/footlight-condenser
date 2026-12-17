require "test_helper"

class Health::PortfolioReportTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  test "retains independent results and resumes without recomputing completed items" do
    health_event(1)
    other = Website.create!(name: "Other", seedurl: "other-report", default_language: "fr")
    report = HealthPortfolioReport.create!(cohort: "all")
    completed = report.items.create!(website_id: other.id, website_name: other.name, seedurl: other.seedurl,
      client: false, status: "completed", summary: { as_of: "prior" }, result: { prior: true })
    item = report.items.create!(website_id: @site.id, website_name: @site.name, seedurl: @site.seedurl, client: true, status: "running")
    removed = report.items.create!(website_id: 99999999, website_name: "Removed", seedurl: "removed", client: false)
    HealthPortfolioReportJob.perform_now(report.id)
    assert_equal "completed_with_issues", report.reload.status
    assert_equal "completed", item.reload.status
    assert_equal true, completed.reload.result["prior"]
    assert_equal "prior", completed.summary["as_of"]
    assert_equal "website_changed_or_removed", removed.reload.error_code
    assert_equal 1, item.summary.dig("confidence", "inspected_webpages")
    assert_equal @site.id, item.result["website_id"]
    assert_equal @site.id, item.summary.dig("resource_list_observation", "website_id")
    refute item.summary["resource_list_observation"].key?("lists")
    assert_not item.update(result: {})
    Health::Assessment.expects(:call).never
    HealthPortfolioReportJob.perform_now(report.id)
  end

  test "new reports exclude templates tests QA copies and inactive sites even with Event Sources" do
    health_event(1)
    @site.update!(schedule_every_days: nil)
    excluded = [
      { name: "Portfolio Template", seedurl: "portfolio-template" },
      { name: "Portfolio Test", seedurl: "portfolio-test" },
      { name: "QA copy", seedurl: "portfolio-qa-copy", test_copy_of_website_id: @site.id },
      { name: "Inactive publisher", seedurl: "portfolio-inactive", operational_status: "inactive" }
    ].map do |attributes|
      site = Website.create!(**attributes, default_language: "fr")
      site.sources.create!(property: @title_property, selected: true, language: "", algorithm_value: "manual=unused")
      site
    end
    assert_equal "active", @site.operational_status
    report = HealthPortfolioReport.request!(cohort: "all")
    assert_includes report.items.pluck(:website_id), @site.id
    assert_empty report.items.pluck(:website_id) & excluded.map(&:id)
    @site.update!(operational_status: "inactive")
    assert_includes report.items.reload.pluck(:website_id), @site.id
  end

  test "all active operational reports include supporting and no-list sites without changing Event reports" do
    support = Website.create!(name: "Supporting publisher", seedurl: "supporting-publisher", default_language: "fr")
    inactive = Website.create!(name: "Inactive publisher", seedurl: "inactive-publisher", operational_status: "inactive")
    refute_includes Distillator::EventSiteSelection.event_content_ids([support.id]), support.id
    report = HealthPortfolioReport.request!(cohort: HealthPortfolioReport::OPERATIONAL_COHORT)
    assert_includes report.items.pluck(:website_id), @site.id
    assert_includes report.items.pluck(:website_id), support.id
    refute_includes report.items.pluck(:website_id), inactive.id
    event_report = HealthPortfolioReport.request!(cohort: "all")
    refute_includes event_report.items.pluck(:website_id), support.id
  end

  test "selection is frozen and active cohort requests reuse the report" do
    health_event(1)
    report = HealthPortfolioReport.request!(cohort: "all")
    assert_includes report.items.pluck(:website_id), @site.id
    assert_equal report.id, HealthPortfolioReport.request!(cohort: "all").id
  end
end
