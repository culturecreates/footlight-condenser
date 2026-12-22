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

  test "shared ResourceList observations are compared for sites even with no ranked finding" do
    site = Website.new(id: 1, name: "RL publisher", seedurl: "rl-publisher", business_importance: 20)
    observation = { configured_list_count: 8, verified_event_list_count: 1, failed_list_count: 7 }
    report = { websites: 1, findings: [], resource_lists: { 1 => observation } }
    central = { sites: [site], actions: { 1 => [] }, primary: {}, resource_lists: { 1 => observation.dup } }
    result = Health::RankingIntegrityAudit.evaluate(sites: [site], report: report, central: central)
    assert_equal "consistent", result[:resource_list_comparisons].sole[:status]
    assert_empty result[:violations]
    central[:resource_lists][1][:verified_event_list_count] = 8
    result = Health::RankingIntegrityAudit.evaluate(sites: [site], report: report, central: central)
    assert_equal "discrepancy", result[:resource_list_comparisons].sole[:status]
    assert_includes result[:violations].pluck(:code), "resource_list_evidence_discrepancy"
  end

  test "historical comparison normalizes persisted JSONB and fresh Ruby values without false changes" do
    at = Time.zone.iso8601("2026-11-26T04:20:27.219493-05:00")
    current = { websites: [{ id: 177, business_importance: 70, client: false }],
      findings: [{ website_id: 177, code: "refresh_overdue", path: "/refresh", observed_at: at, position: 1 }],
      central_actions: [{ website_id: 177, issue: "refresh_overdue", zone: :now, observed_at: at, position: 10 }] }
    persisted = ActiveSupport::JSON.decode(ActiveSupport::JSON.encode(current))
    assert_kind_of String, persisted["findings"].sole["observed_at"]
    assert_equal "now", persisted["central_actions"].sole["zone"]
    assert_equal({ websites: [], findings: [], central_actions: [] }, Health::RankingIntegrityAudit.changes(persisted, current))

    changed = current.deep_dup
    changed[:findings].sole[:observed_at] = at + 1.second
    changed[:central_actions].sole[:zone] = :plan
    changed[:central_actions].sole[:position] = 11
    changed[:websites].sole[:business_importance] = 30
    result = Health::RankingIntegrityAudit.changes(persisted, changed)
    assert_equal [70, 30], result[:websites].sole[:fields]["business_importance"]
    assert_equal [at.as_json, (at + 1.second).as_json], result[:findings].sole[:fields]["observed_at"]
    assert_equal({ "zone" => ["now", "plan"], "position" => [10, 11] }, result[:central_actions].sole[:fields])
    assert_nil result[:central_actions].sole[:fields]["observed_at"]
  end

  test "audit detects a misapplied manual priority adjustment" do
    site = Website.new(id: 1, name: "Co-motion Laval", seedurl: "co-motion-ca", business_importance: 70)
    row = { website_id: 1, website_name: site.name, client: true, business_importance: 70,
      priority: 4, intervention_tier: 3, code: "missing", path: "/one", priority_adjustment: -1, effective_priority: 3 }
    assert_empty Health::RankingIntegrityAudit.evaluate(sites: [site], report: { websites: 1, findings: [row] })[:violations]
    row[:effective_priority] = 2
    assert_includes Health::RankingIntegrityAudit.evaluate(sites: [site], report: { websites: 1, findings: [row] })[:violations].pluck(:code), "invalid_priority_adjustment"
  end

  test "daily comparison records legitimate changes without treating them as violations" do
    old = { websites: [{ id: 1, business_importance: 50 }], findings: [] }
    new = { websites: [{ id: 1, business_importance: 70 }], findings: [] }
    change = Health::RankingIntegrityAudit.changes(old, new)[:websites].sole
    assert_equal [50, 70], change[:fields]["business_importance"]
  end
end
