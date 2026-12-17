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
    assert_operator nodes["refresh"][:radius], :>, nodes["artsdata"][:radius]
    assert_equal({ 0 => 1, 1 => 1 }, map.center[:priority_counts])
    assert_nil nodes["discovery"][:exposure]
    assert_equal "?", nodes["discovery"][:value]
    branch = Health::ActionMap.new(**options, focus: "refresh")
    assert_equal %w[task-failed task-succeeded], branch.nodes.pluck(:id)
    site.operational_status = "inactive"
    assert_not Health::ActionMap.new(**options).nodes.any? { |n| n[:zone] == :now }
  end

  test "adjusted domain and finding labels preserve technical geometry and aggregate priorities independently" do
    site = websites(:one)
    issues = [{ code: "refresh_overdue", priority: 0, state: "caution", path: "/health", summary: "Overdue" },
      { code: "other_problem_example", priority: 5, state: "caution", path: "/health", summary: "Problem" },
      { code: "other_missing_example", priority: 6, state: "caution", path: "/health", summary: "Missing" }]
    options = { website: site, routes: Rails.application.routes.url_helpers }
    before = Health::ActionMap.new(**options, assessment: { operational_issues: issues })
    adjusted = [issues[0].merge(effective_priority: 1, priority_adjustment: 1),
      issues[1].merge(effective_priority: 6, priority_adjustment: 1),
      issues[2].merge(effective_priority: 5, priority_adjustment: -1)]
    after = Health::ActionMap.new(**options, assessment: { operational_issues: adjusted })
    assert_equal before.nodes.map { |n| n.slice(:id, :priority, :state, :zone, :x, :y, :radius) },
      after.nodes.map { |n| n.slice(:id, :priority, :state, :zone, :x, :y, :radius) }
    assert_equal before.center[:priority_counts], after.center[:priority_counts]
    nodes = after.nodes.index_by { |n| n[:id] }
    assert_equal [0, 1, "P0 → P1"], nodes["refresh"].values_at(:priority, :effective_priority, :priority_label)
    assert_equal [5, 5, "P5"], nodes["statements"].values_at(:priority, :effective_priority, :priority_label)
    branch = Health::ActionMap.new(**options, assessment: { operational_issues: adjusted }, focus: "statements")
    assert_equal ["P5 → P6", "P6 → P5"], branch.nodes.pluck(:priority_label)
  end

  test "widespread RL extraction finding belongs to Discovery, not Other" do
    site = websites(:one)
    code = Health::DiscoveryFailurePattern::CODE
    report = { resource_list_observation: { configured_list_count: 8, event_list_count: 8,
      verified_event_list_count: 1, failed_list_count: 7 },
      operational_issues: [{ code: code, priority: 1, state: "danger", summary: "Pagination", path: "/health" }] }
    map = Health::ActionMap.new(website: site, assessment: report, routes: Rails.application.routes.url_helpers)
    nodes = (map.nodes + map.overflow).index_by { |node| node[:id] }
    assert_equal ["danger", 1], nodes.fetch("discovery").values_at(:state, :priority)
    assert_equal "1/8 RL verified", nodes.fetch("discovery")[:value]
    assert_equal [code], nodes.fetch("discovery")[:issues].pluck(:code)
    refute nodes.key?("other")
  end

  test "Discovery branch preserves the worse of shared RL attention and existing traffic evidence" do
    site = websites(:one)
    options = { website: site, routes: Rails.application.routes.url_helpers }
    lists = { configured_list_count: 2, event_list_count: 2, verified_event_list_count: 1, failed_list_count: 0,
      attention_state: "caution" }
    { "good" => "caution", "danger" => "danger" }.each do |existence, expected|
      map = Health::ActionMap.new(**options, assessment: { traffic_signals: { existence: existence }, resource_list_observation: lists })
      discovery = (map.nodes + map.overflow).find { |node| node[:id] == "discovery" }
      assert_equal [expected, "1/2 RL verified"], discovery.values_at(:state, :value)
    end
  end

  test "crowded branches retain overflow and independent non-overlapping spokes" do
    site = websites(:one)
    issues = 9.times.map { |i| { code: "other_problem_#{i}", priority: 4, state: "danger", path: "/health", summary: "Finding #{i}" } }
    map = Health::ActionMap.new(website: site, assessment: { operational_issues: issues },
      routes: Rails.application.routes.url_helpers, focus: "statements")
    assert_equal 4, map.nodes.size
    assert_equal 5, map.overflow.size
    map.nodes.combination(2) do |a, b|
      assert_operator Math.hypot(a[:x] - b[:x], a[:y] - b[:y]), :>, a[:radius] + b[:radius] + 10
    end
    map.nodes.each do |node|
      map.nodes.reject { |other| other.equal?(node) }.each do |other|
        dx, dy = other[:x] - 560, other[:y] - 400
        px, py = node[:x] - 560, node[:y] - 400
        t = ((px * dx + py * dy).to_f / (dx * dx + dy * dy)).clamp(0.0, 1.0)
        assert_operator Math.hypot(px - t * dx, py - t * dy), :>, node[:radius] + 5
      end
    end
  end
end
