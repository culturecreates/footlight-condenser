require "test_helper"

class HealthRankingAuditJobTest < ActiveJob::TestCase
  self.fixture_table_names = []
  self.use_transactional_tests = false

  setup do
    @day = Date.new(2001, 1, 1)
    HealthRankingAudit.where(scheduled_on: @day).delete_all
  end

  teardown { HealthRankingAudit.where(scheduled_on: @day).delete_all }

  test "daily capture is persisted once and duplicate delivery is a no-op" do
    payload = { version: 1, websites: [], findings: [], violations: [] }
    Health::RankingIntegrityAudit.expects(:capture).once.returns(payload)
    assert_difference("HealthRankingAudit.count", 1) do
      2.times { HealthRankingAuditJob.perform_now(@day.iso8601) }
    end
    assert_equal "passed", HealthRankingAudit.find_by!(scheduled_on: @day).status
  end

  test "consecutive persisted captures report no changes for identical timestamp and quadrant evidence" do
    next_day = @day + 1
    HealthRankingAudit.where(scheduled_on: next_day).delete_all
    at = Time.zone.iso8601("2026-11-26T04:20:27.219493-05:00")
    payload = { version: Health::RankingIntegrityAudit::VERSION, websites: [{ id: 177, business_importance: 70 }],
      findings: [{ website_id: 177, code: "refresh_overdue", path: "/refresh", observed_at: at }],
      central_actions: [{ website_id: 177, zone: :now, observed_at: at }], violations: [] }
    Health::RankingIntegrityAudit.expects(:capture).twice.returns(payload.deep_dup, payload.deep_dup)
    HealthRankingAuditJob.perform_now(@day.iso8601)
    first = HealthRankingAudit.find_by!(scheduled_on: @day)
    HealthRankingAuditJob.perform_now(next_day.iso8601)
    second = HealthRankingAudit.find_by!(scheduled_on: next_day)
    assert_equal "passed", second.status
    assert_equal first.id, second.payload["previous_audit_id"]
    assert_equal({ "websites" => [], "findings" => [], "central_actions" => [] }, second.payload["changes"])
  ensure
    HealthRankingAudit.where(scheduled_on: next_day).delete_all if next_day
  end

  test "capture failure persists incomplete rather than passing" do
    Health::RankingIntegrityAudit.expects(:capture).raises(RuntimeError)
    HealthRankingAuditJob.perform_now(@day.iso8601)
    assert_equal "incomplete", HealthRankingAudit.find_by!(scheduled_on: @day).status
  end
end
