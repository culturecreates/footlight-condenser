require "test_helper"

class Health::RankingReconciliationTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  test "shared refresh evidence reconciles across consumers and detects missing timestamp or counterpart" do
    site = Website.new(id: 19, name: "Site", seedurl: "example-org", business_importance: 50)
    at = Time.utc(2026, 12, 15, 12)
    issue = { code: "refresh_overdue", priority: 0, state: "caution", observed_at: at }
    action = Distillator::WebsiteActionSummary::Action.new(code: :refresh_overdue, priority: :p0, title: "Refresh overdue", evidence: issue)
    row = issue.merge(website_id: site.id, website_name: site.name, client: site.business_client?,
      business_importance: site.business_importance, path: "/refresh", intervention_tier: 2)
    central = { actions: { site.id => [action] }, primary: { site.id => action }, sites: [site] }
    report = { websites: 1, findings: [row] }
    result = Health::RankingIntegrityAudit.evaluate(sites: [site], report: report, central: central)
    assert_empty result[:violations]
    assert_equal "consistent", result[:reconciliation][:comparisons].sole[:status]
    assert_equal :now, result[:central_actions].sole[:zone]
    action.evidence = issue.except(:observed_at)
    result = Health::RankingIntegrityAudit.evaluate(sites: [site], report: report, central: central)
    assert_includes result[:violations].pluck(:code), "evidence_discrepancy"
    assert result[:reconciliation][:comparisons].sole[:differences].key?(:observed_at)
    central[:actions][site.id] = []
    central[:primary][site.id] = nil
    result = Health::RankingIntegrityAudit.evaluate(sites: [site], report: report, central: central)
    assert_includes result[:violations].pluck(:code), "missing_or_ambiguous_counterpart"
  end

  test "unmapped recommendation remains explicitly unverified and never becomes a fake counterpart" do
    site = Website.new(id: 1, name: "Site", seedurl: "example-org", business_importance: 20)
    action = Distillator::WebsiteActionSummary::Action.new(code: :validation_required, priority: :p2, evidence: {}, title: "Validation needed")
    result = Health::RankingReconciliation.call(sites: [site], central: { actions: { 1 => [action] } }, report: { findings: [] })
    assert_empty result[:violations]
    assert_empty result[:comparisons]
    assert_equal 1, result[:central_only_or_unmapped]
    assert_equal :observe, Health::CentralActionRanks.zone(Health::RankingProjection.for_action(site, action))
  end
end
