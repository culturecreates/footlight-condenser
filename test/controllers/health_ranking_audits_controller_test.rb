require "test_helper"

class HealthRankingAuditsControllerTest < ActionDispatch::IntegrationTest
  self.fixture_table_names = []

  test "history and evidence are read-only; manual audit is a POST" do
    audit = HealthRankingAudit.create!(captured_at: Time.current, status: "incomplete", duration_ms: 1,
      payload: { reason: "Capture failed", error_class: "RuntimeError" })
    assert_no_difference("HealthRankingAudit.count") do
      get health_ranking_audits_path
      assert_response :success
      get health_ranking_audit_path(audit)
      assert_response :success
      assert_select "[role=alert]", text: /Incomplete/
      get health_ranking_audit_path(audit, format: :json)
      assert_response :success
      assert_equal "incomplete", JSON.parse(response.body)["status"]
    end
    HealthRankingAuditJob.expects(:perform_later).returns(true)
    post health_ranking_audits_path
    assert_redirected_to health_ranking_audits_path
  end
end
