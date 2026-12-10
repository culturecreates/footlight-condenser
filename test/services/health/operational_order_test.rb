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

  test "client priority then level then recorded affected count not alphabetical order" do
    issues = [
      { code: "small", priority: 6, affected_count: 2, state: "caution", client: true },
      { code: "unknown", priority: 6, state: "danger", client: true },
      { code: "large", priority: 6, affected_count: 713, state: "caution", client: true },
      { code: "urgent", priority: 1, client: true },
      { code: "nonclient", priority: 1, client: false },
      { code: "system", priority: 0, client: false }
    ]
    sorted = issues.sort_by { |row| Health::OperationalOrder.key(row, client: row[:client], name: row[:code]) }
    assert_equal %w[system urgent large small unknown nonclient], sorted.pluck(:code)
    assert_equal Health::OperationalOrder.key(issues.first), Health::OperationalOrder.key(issues.first.stringify_keys)
  end
end
