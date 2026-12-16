require "test_helper"

class Health::PriorityAdjustmentsTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @site = Website.create!(name: "Adjustment test", seedurl: "adjustment-test-org", business_importance: 50)
    @at = Time.utc(2026, 12, 15, 12)
    @service = Health::PriorityAdjustments
  end

  test "shared adjustment preserves technical severity and expires at the boundary" do
    row = HealthPriorityAdjustment.create!(website: @site, finding_key: @service.key("health", "refresh_overdue"),
      adjustment: 1, expires_at: @at + 1.day, reason: "Known problem")
    issue = { code: "refresh_overdue", priority: 0, state: "caution", observed_at: @at }
    lookup = @service.for_websites([@site], as_of: @at)
    local = @service.apply(@site, "health", [issue], lookup).sole
    portfolio = @service.apply(@site, "portfolio", [issue], lookup).sole
    action = Distillator::WebsiteActionSummary::Action.new(code: :refresh_overdue, priority: :p0, title: "Refresh overdue", evidence: issue)
    @service.apply_actions(@site, [action], lookup)
    rank = Health::RankingProjection.for_action(@site, action)
    assert_equal 0, rank.priority
    assert_equal 1, rank.effective_priority
    assert_equal 3, rank.tier
    assert_equal 0, local[:priority]
    assert_equal "caution", local[:state]
    assert_equal local, portfolio
    assert_equal Health::RankingProjection.for_website(@site, local).key, rank.key
    assert_equal issue, @service.apply(@site, "health", [issue], @service.for_websites([@site], as_of: row.expires_at)).sole
    refute issue.key?(:effective_priority)
  end

  test "unmapped findings and ambiguous duplicate codes are not adjusted across scopes" do
    issue = { code: "unresolved_date_evidence", priority: 6, state: "caution" }
    HealthPriorityAdjustment.create!(website: @site, finding_key: @service.key("health", issue[:code]), adjustment: 1)
    lookup = @service.for_websites([@site], as_of: @at)
    assert_equal 7, @service.apply(@site, "health", [issue], lookup).sole[:effective_priority]
    assert_equal [issue], @service.apply(@site, "central", [issue], lookup)
    assert_equal [issue, issue], @service.apply(@site, "health", [issue, issue], lookup)
    assert_equal 0, @service.effective(0, -1)
  end

  test "adjustment can change primary recommendation without changing technical action priority" do
    action = ->(code, priority) { Distillator::WebsiteActionSummary::Action.new(code: code, priority: priority, title: code.to_s, evidence: {}) }
    first = action.call(:missing_event_fields, :p1)
    second = action.call(:validation_outdated, :p2)
    HealthPriorityAdjustment.create!(website: @site, finding_key: @service.key("central", "missing_event_fields"), adjustment: 1)
    HealthPriorityAdjustment.create!(website: @site, finding_key: @service.key("central", "validation_outdated"), adjustment: -1)
    @service.apply_actions(@site, [first, second], @service.for_websites([@site], as_of: @at))
    primary = Health::CentralActionRanks.primary_actions({ @site.id => [first, second] }, "all")
    assert_equal second, primary[@site.id]
    assert_equal :p2, second.priority
    assert_equal :now, Health::CentralActionRanks.zone(Health::RankingProjection.for_action(@site, second))
  end
end
