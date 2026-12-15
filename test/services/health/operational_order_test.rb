require "test_helper"

class Health::OperationalOrderTest < ActiveSupport::TestCase
  self.fixture_table_names = []
  test "saved missing or problem status outranks retry and currency exposure within the same impact class" do
    rows = [{ priority: 4, code: "currency", attention_rank: 2, affected_count: 500 },
      { priority: 4, code: "failure", attention_rank: 1, affected_count: 100 },
      { priority: 4, code: "missing", attention_rank: 0, affected_count: 1 },
      { priority: 4, code: "problem", attention_rank: 0, affected_count: 5 }]
    assert_equal %w[problem missing failure currency], rows.sort_by { |row| Health::OperationalOrder.key(row) }.pluck(:code)
  end

  test "client SLA tiers then raw severity and recorded technical impact" do
    issues = [
      { code: "small", priority: 6, affected_count: 2, state: "caution", client: true },
      { code: "unknown", priority: 6, state: "danger", client: true },
      { code: "large", priority: 6, affected_count: 713, state: "caution", client: true },
      { code: "urgent", priority: 1, client: true },
      { code: "nonclient", priority: 1, client: false },
      { code: "larger_nonclient", priority: 6, client: false, affected_count: 900 },
      { code: "system", priority: 0, client: false }
    ]
    sorted = issues.sort_by { |row| Health::OperationalOrder.key(row, client: row[:client], name: row[:code]) }
    assert_equal %w[urgent system nonclient large small unknown larger_nonclient], sorted.pluck(:code)
    assert_equal Health::OperationalOrder.key(issues.first), Health::OperationalOrder.key(issues.first.stringify_keys)
  end

  test "business importance has strict priority and client boundaries" do
    order = Health::OperationalOrder
    rows = [[1, true, 99], [0, false, 0], [0, true, 0], [0, false, 99], [0, true, 70], [0, true, 25]]
    sorted = rows.sort_by { |p, c, b| order.priority_key(p, client: c, importance: b) }
    assert_equal [[0, true, 70], [0, true, 25], [0, true, 0], [1, true, 99], [0, false, 99], [0, false, 0]], sorted
    assert_equal order.score(0, client: false), order.score(2, client: true)
    assert_equal order.score(1, client: false), order.score(3, client: true)
    assert_equal 0, order.tier(0, client: true)
    assert_equal 8, order.tier(6, client: false)
    assert_equal [[0, false, 0], [2, true, 99]], [[2, true, 99], [0, false, 0]].sort_by { |p, c, b| order.priority_key(p, client: c, importance: b) }
    assert_equal order.business_weight(client: true, importance: nil), 100
    assert_equal 1, order.key({ priority: 0, affected_count: 900 }, client: false, importance: 99) <=> order.key({ priority: 0, affected_count: 1 }, client: true)
  end
end
