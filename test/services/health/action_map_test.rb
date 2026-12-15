require "test_helper"

class Health::ActionMapTest < ActiveSupport::TestCase
  test "P0 and P1 independent, scoped impact, unknown distinct and suspended not urgent" do
    site = websites(:one)
    report = { summary: { state: "danger" }, refresh_observation: { state: "blocked", cycle_id: 3, task_counts: { "failed" => 32, "succeeded" => 10 } },
      delivery_expectation: { state: "overdue" }, traffic_signals: { validity: "good", freshness: "caution" },
      measurements: { "events.saved_requirements" => { numerator: 36, denominator: 36 }, "extraction.outside_age_target" => { numerator: 779, denominator: 872 } },
      operational_issues: [{ code: "refresh_cycle_blocked", priority: 0, state: "danger" }, { code: "artsdata_acknowledgement_overdue", priority: 1, state: "danger" }] }
    options = { website: site, assessment: report, routes: Rails.application.routes.url_helpers }
    map = Health::ActionMap.new(**options)
    nodes = map.nodes.index_by { |n| n[:id] }
    assert_equal [:now, :now, :plan, :observe], nodes.values_at("refresh", "artsdata", "statements", "events").pluck(:zone)
    assert_in_delta 32.0 / 42, nodes["refresh"][:exposure]
    assert_nil nodes["discovery"][:exposure]
    assert_equal "?", nodes["discovery"][:value]
    branch = Health::ActionMap.new(**options, focus: "refresh")
    assert_equal %w[task-failed task-succeeded], branch.nodes.pluck(:id)
    site.operational_status = "inactive"
    assert_not Health::ActionMap.new(**options).nodes.any? { |n| n[:zone] == :now }
  end
end
