require "test_helper"

class Health::RankingProjectionTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  test "complete key resolves equal BI using known count and attention before count" do
    make = ->(count, attention = 0, webpages = 0) {
      Health::RankingProjection.new(issue: { priority: 1, code: "missing", affected_count: count,
        attention_rank: attention, affected_webpages: webpages }, client: true, importance: 70, name: "Site", website_id: 1)
    }
    assert_equal(-1, make.call(15).key <=> make.call(10).key)
    assert_equal(-1, make.call(10, 0).key <=> make.call(15, 1).key)
    assert_equal(-1, make.call(0).key <=> make.call(nil).key)
    assert_equal(-1, make.call(10, 0, 15).key <=> make.call(10, 0, 12).key)
    assert_equal 8000, make.call(15).score
    assert_equal [1, 1, -70], make.call(15).key.first(3)
  end

  test "Central Action uses actual event count and does not manufacture unknown impact" do
    site = Website.new(id: 1, seedurl: "co-motion-ca", name: "Co-motion Laval", business_importance: 70)
    action = Distillator::WebsiteActionSummary::Action.new(priority: :p1, code: :missing_event_fields,
      title: "Missing Dates", evidence: { event_count: 15 })
    rank = Health::RankingProjection.for_action(site, action)
    assert_equal 15, rank.issue[:affected_count]
    assert_equal "Event identities", rank.issue[:affected_unit]
    assert_equal [1, 1, -70, 0, 0, -15], rank.key.first(6)
    action.evidence = {}
    assert_nil Health::RankingProjection.for_action(site, action).issue[:affected_count]
    action.priority = :progress
    assert_nil Health::RankingProjection.for_action(site, action)
  end
end
