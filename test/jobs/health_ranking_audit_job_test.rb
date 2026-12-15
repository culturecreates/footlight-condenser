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

  test "capture failure persists incomplete rather than passing" do
    Health::RankingIntegrityAudit.expects(:capture).raises(RuntimeError)
    HealthRankingAuditJob.perform_now(@day.iso8601)
    assert_equal "incomplete", HealthRankingAudit.find_by!(scheduled_on: @day).status
  end
end
