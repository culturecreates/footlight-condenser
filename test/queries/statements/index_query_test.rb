require "test_helper"

class Statements::IndexQueryTest < ActiveSupport::TestCase
  test "filters by cache and status" do
    results = Statements::IndexQuery.call(
      filters: { cache: "MyString", status: "initial" },
      sort: "cache",
      direction: "asc",
      page: 1,
      per_page: 50
    )

    assert results.all? { |statement| statement.cache.include?("MyString") }
    assert results.all? { |statement| statement.status == "initial" }
  end

  test "Event history filters old Events without hiding other resource classes" do
    old = statements(:startDate)
    current = statements(:one)
    place = statements(:three)
    args = { sort: "id", direction: "asc", page: nil, per_page: nil, paginate: false }

    active = Statements::IndexQuery.call(filters: { event_state: "active" }, **args).pluck(:id)
    assert_not_includes active, old.id
    assert_includes active, current.id
    assert_includes active, place.id

    archived = Statements::IndexQuery.call(filters: { event_state: "archived" }, **args).pluck(:id)
    assert_includes archived, old.id
    assert_not_includes archived, current.id
    assert_not_includes archived, place.id

    all = Statements::IndexQuery.call(filters: { event_state: "all" }, **args).pluck(:id)
    assert_includes all, old.id
    assert_includes all, current.id
    assert_includes all, place.id
  end

  test "Event Statements leave normal views immediately upon archive date" do
    webpage = webpages(:eventPage)
    webpage.update!(archive_date: 12.hours.ago)
    args = { sort: "id", direction: "asc", page: nil, per_page: nil, paginate: false }

    active = Statements::IndexQuery.call(filters: { event_state: "active" }, **args).pluck(:id)
    archived = Statements::IndexQuery.call(filters: { event_state: "archived" }, **args).pluck(:id)
    assert_not_includes active, statements(:startDate).id
    assert_includes archived, statements(:startDate).id
  end

  test "falls back on invalid sort and direction" do
    results = Statements::IndexQuery.call(filters: {}, sort: "bogus", direction: "sideways", page: 1, per_page: 50)

    assert_equal Statement.order(:id).limit(results.length).pluck(:id), results.map(&:id)
  end
end
