require "test_helper"

class HealthDashboardControllerTest < ActionDispatch::IntegrationTest
  self.fixture_table_names = []

  test "portfolio operations reads receipts without full assessments or enqueuing work" do
    site = Website.create!(name: "Co-motion Laval", seedurl: "co-motion-ca", default_language: "fr")
    site.resource_list_refresh_runs.create!(status: "failed")
    Health::Assessment.expects(:routine).never
    Health::Assessment.expects(:call).never
    Health::ArtsdataAccounting.expects(:call).never
    assert_no_difference("HealthDiagnosticRun.count") do
      get health_dashboard_path(tab: "operations", cohort: "all", days: 90)
      assert_response :success
      assert_select "#health-portfolio-operations [data-portfolio-finding='collection_failed'][data-risk-priority='2']", count: 1
      assert_select "#resource-list-health-portfolio [data-resource-list-website-id='#{site.id}']", count: 1
      assert_select "#health-artsdata-accounting", count: 0
    end
  end

  test "Ranks exposes receipt ordering and unranked inventory without full assessments" do
    client = Website.create!(name: "Co-motion Laval", seedurl: "co-motion-ca", business_importance: 70)
    other = Website.create!(name: "Other", seedurl: "other-rank-site")
    client.resource_list_refresh_runs.create!(status: "failed")
    Health::Assessment.expects(:routine).never
    Health::Assessment.expects(:call).never
    get health_dashboard_path(tab: "ranks", cohort: "all")
    assert_response :success
    assert_select "#health-ranks [data-ranking-website-id='#{client.id}'][data-technical-priority='2'][data-business-client='true'][data-business-importance='70'][data-intervention-tier='2'][data-intervention-score='7000']", count: 1
    assert_select "#health-ranks [data-rank-inventory-website-id='#{other.id}']", text: /No ranked finding/
    assert_select "#health-central-ranks [data-resource-list-website-id='#{other.id}']", count: 1
    get health_dashboard_path(tab: "ranks", cohort: "all", website_id: client.id)
    assert_response :success
    assert_select "[data-rank-inventory-website-id='#{other.id}']", count: 0
  end

  test "global map includes each scoped Website exactly once and shares Central ranks without full assessments" do
    client = Website.create!(name: "Co-motion Laval", seedurl: "co-motion-ca", default_language: "fr", business_importance: 70)
    other = Website.create!(name: "Other Map", seedurl: "other-map-site", default_language: "fr")
    inactive = Website.create!(name: "Inactive Map", seedurl: "inactive-map-site", default_language: "fr", operational_status: "inactive")
    Health::Assessment.expects(:routine).never
    Health::Assessment.expects(:call).never
    get health_dashboard_path(tab: "map", cohort: "all")
    assert_response :success
    assert_select "[data-portfolio-zone]", count: 4
    assert_select "[data-portfolio-website-id='#{client.id}']", count: 1
    assert_select "[data-portfolio-website-id='#{other.id}']", count: 1
    assert_select "[data-portfolio-website-id='#{other.id}'] [data-resource-list-website-id='#{other.id}']", count: 1
    assert_select "[data-portfolio-website-id='#{inactive.id}']", count: 0
    assert_select "a[href='#{website_health_map_path(client)}']", count: 1
  end

  test "reporting period is carried into Website drill-down and back" do
    site = Website.create!(name: "Co-motion Laval", seedurl: "co-motion-ca", default_language: "fr")
    Message.create!(artifact: site.seedurl, message: "Artsdata import result: {:code=>422}", created_at: 40.days.ago)
    get health_dashboard_path(cohort: "all", days: 90)
    assert_response :success
    assert_select "a[href='#{website_health_path(site, tab: "artsdata", days: 90, cohort: "all")}']", count: 1
    get website_health_path(site, tab: "artsdata", days: 90, cohort: "all")
    assert_response :success
    assert_select "#health-artsdata-accounting", text: /1 import callbacks not confirmed/
    assert_select "select[name='days'] option[value='90'][selected]", count: 1
    assert_select "a[href='#{health_dashboard_path(days: 90, cohort: "all")}']", count: 1
    get website_health_path(site, tab: "artsdata", days: 7)
    assert_response :success
    assert_select "#health-artsdata-no-messages [data-artsdata-artifact='#{site.seedurl}']", count: 1
    get website_health_path(site, tab: "artsdata", days: "999")
    assert_response :bad_request
  end

  test "client cohort is default and all sites are available without sticky Website context" do
    client = Website.create!(name: "Co-motion Laval", seedurl: "co-motion-ca", default_language: "fr")
    other = Website.create!(name: "Other Health artifact", seedurl: "other-health-artifact", default_language: "fr")
    cookies[:seedurl] = other.seedurl
    Message.create!(artifact: client.seedurl, message: "Passed SHACL")
    Message.create!(artifact: other.seedurl, message: "Unknown callback")
    assert_no_difference("Message.count") do
      get health_dashboard_path
      assert_response :success
      assert_select "[data-artsdata-artifact='#{client.seedurl}']", count: 1
      assert_select "[data-artsdata-artifact='#{other.seedurl}']", count: 0
      assert_select ".condenser-header__website", count: 0
      get health_dashboard_path(cohort: "all", days: 7)
      assert_response :success
      assert_select "[data-artsdata-artifact='#{other.seedurl}']", count: 1
      get health_dashboard_path(cohort: "unknown")
      assert_response :bad_request
    end
  end
end
