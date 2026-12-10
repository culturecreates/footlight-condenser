require "test_helper"

class HealthDashboardControllerTest < ActionDispatch::IntegrationTest
  self.fixture_table_names = []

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
