require "test_helper"

class HealthPriorityAdjustmentsControllerTest < ActionDispatch::IntegrationTest
  self.fixture_table_names = []

  test "adjust and reset a recorded portfolio finding without changing the Website or receipts" do
    site = Website.create!(name: "Priority trial", seedurl: "priority-trial-org", business_importance: 50)
    site.resource_list_refresh_runs.create!(status: "failed")
    params = { finding_scope: "portfolio", finding_code: "collection_failed", adjustment: "-1", duration: "day", reason: "Client request" }
    before = site.reload.attributes
    assert_difference("HealthPriorityAdjustment.count", 1) do
      post website_priority_adjustment_path(site), params: params
      assert_response :see_other
    end
    assert_equal before, site.reload.attributes
    get health_dashboard_path(tab: "ranks", cohort: "all", website_id: site.id)
    assert_response :success
    assert_select "#health-ranks [data-technical-priority='2'][data-effective-priority='1'][data-intervention-tier='3']", count: 1
    report = Health::PortfolioOperations.call(websites: [site])
    result = Health::RankingIntegrityAudit.evaluate(sites: [site], report: report)
    assert_empty result[:violations]
    assert_difference("HealthPriorityAdjustment.count", -1) do
      post website_priority_adjustment_path(site), params: params.merge(adjustment: "0")
      assert_response :see_other
    end
    assert_equal 2, Health::PortfolioOperations.call(websites: [site])[:findings].sole[:priority]
  end

  test "invalid or nonexistent findings cannot create an adjustment" do
    site = Website.create!(name: "No finding", seedurl: "no-adjustment-org")
    assert_no_difference("HealthPriorityAdjustment.count") do
      post website_priority_adjustment_path(site), params: { finding_scope: "portfolio", finding_code: "collection_failed", adjustment: "-2", duration: "day" }
      assert_response :bad_request
      post website_priority_adjustment_path(site), params: { finding_scope: "portfolio", finding_code: "collection_failed", adjustment: "-1", duration: "day" }
      assert_response :unprocessable_entity
    end
  end
end
