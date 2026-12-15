require "test_helper"

class Health::RankingIntegrityAuditTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  test "independent audit detects reversed counts, tier and score defects" do
    site = Website.new(id: 1, name: "Co-motion Laval", seedurl: "co-motion-ca", business_importance: 70)
    row = { website_id: 1, website_name: site.name, client: true, business_importance: 70,
      priority: 1, intervention_tier: 1, code: "missing", path: "/one", affected_count: 10 }
    larger = row.merge(affected_count: 15, path: "/two")
    report = { websites: 1, findings: [larger, row] }
    result = Health::RankingIntegrityAudit.evaluate(sites: [site], report: report)
    assert_empty result[:violations]
    report[:findings] = [row, larger.merge(intervention_tier: 2)]
    violations = Health::RankingIntegrityAudit.evaluate(sites: [site], report: report)[:violations].pluck(:code)
    assert_includes violations, "ordering_violation"
    assert_includes violations, "tier_mismatch"
    Health::OperationalOrder.stubs(:score).returns(123)
    assert_includes Health::RankingIntegrityAudit.evaluate(sites: [site], report: report)[:violations].pluck(:code), "score_mismatch"
  end

  test "daily comparison records legitimate changes without treating them as violations" do
    old = { websites: [{ id: 1, business_importance: 50 }], findings: [] }
    new = { websites: [{ id: 1, business_importance: 70 }], findings: [] }
    change = Health::RankingIntegrityAudit.changes(old, new)[:websites].sole
    assert_equal [50, 70], change[:fields]["business_importance"]
  end
end
