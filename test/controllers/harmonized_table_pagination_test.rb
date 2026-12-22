require "test_helper"

class HarmonizedTablePaginationTest < ActionDispatch::IntegrationTest
  test "properties expose the entire filtered catalog through pages and show all" do
    records = 31.times.map do |i|
      Property.create!(label: "Pagination property", uri: "https://example.org/pagination/#{i}", rdfs_class: rdfs_classes(:one))
    end
    expected = records.map(&:id).sort
    get properties_path, params: { term: "Pagination property", direction: "desc" }
    assert_response :success
    assert_select ".harmonized-table-pagination", 2
    assert_select ".harmonized-table-pagination-summary", text: /Showing 1–25 of 31 matching records/, count: 2
    assert_equal expected.first(25), property_ids

    href = pagination_link("a.next_page")
    assert_query href, "term" => "Pagination property", "direction" => "desc", "page" => "2"
    get href
    assert_response :success
    assert_select ".harmonized-table-pagination-summary", text: /Showing 26–31 of 31 matching records/, count: 2
    assert_equal expected.last(6), property_ids

    href = pagination_link("a[data-show-all]")
    assert_query href, "term" => "Pagination property", "direction" => "desc", "per_page" => Properties::IndexQuery::MAX_PER_PAGE.to_s
    assert_nil query_params(href)["page"]
    get href
    assert_response :success
    assert_equal expected, property_ids
    assert_select ".harmonized-table-pagination a.next_page", 0
  end

  test "classes navigate past the default page and recover from an out-of-range page" do
    27.times { |i| RdfsClass.create!(name: format("Pagination class %02d", i)) }
    get rdfs_classes_path, params: { term: "Pagination class" }
    assert_response :success
    assert_select ".rdfs-classes-table tbody tr", count: 25
    get pagination_link("a.next_page")
    assert_response :success
    assert_select ".rdfs-classes-table tbody tr", count: 2
    assert_select ".harmonized-table-pagination-summary", text: /Showing 26–27 of 27 matching records/, count: 2

    get rdfs_classes_path, params: { term: "Pagination class", page: 99 }
    assert_response :success
    assert_select ".harmonized-table-pagination-summary", text: /No records on page 99/, count: 2
    get pagination_link("a", "Return to first page")
    assert_response :success
    assert_select ".rdfs-classes-table tbody tr", count: 25
  end

  test "source navigation retains website and filters and resizing starts on page one" do
    site = websites(:two)
    records = 3.times.map do |i|
      Source.create!(website: site, property: properties(:two), algorithm_value: "pagination source #{i}",
                     language: "fr", selected: false, render_js: false)
    end
    filter = { "seedurl" => site.seedurl, "term" => "pagination source", "selected" => "false",
               "language" => "fr", "sort" => "id", "direction" => "desc", "per_page" => "1" }
    get sources_path, params: filter
    assert_response :success
    assert_select ".sources-table tbody tr td:first-child strong", text: records.last.id.to_s
    href = pagination_link("a.next_page")
    assert_query href, filter.merge("page" => "2")
    get href
    assert_response :success
    assert_select ".sources-table tbody tr td:first-child strong", text: records[1].id.to_s
    href = pagination_link("a[data-page-size='50']")
    assert_query href, filter.merge("per_page" => "50")
    assert_nil query_params(href)["page"]
    get href
    assert_response :success
    assert_select ".sources-table tbody tr", count: 3
  end

  test "event pagination preserves the nested website route and event filters" do
    rows = (1..27).to_h do |id|
      number = format("%02d", id)
      ["pagination:#{number}", {
        "title" => { cache: "Pagination event #{number}", status: "ok" },
        "dates" => { cache: "2030-01-01", status: "ok" },
        "location" => { cache: "Venue", status: "ok" },
        archive_date: { cache: Date.new(2030, 1, 2) }
      }]
    end
    Events::IndexQuery.any_instance.stubs(:website_statements_by_event).returns(rows)
    get website_events_path(seedurl: "one"), params: { term: "Pagination event", sort: "title", direction: "desc" }
    assert_response :success
    assert_select ".events-table tbody tr", count: 25
    href = pagination_link("a.next_page")
    assert_equal "/websites/one/events", URI.parse(href).path
    assert_query href, "term" => "Pagination event", "sort" => "title", "direction" => "desc", "page" => "2"
    get href
    assert_response :success
    assert_select ".events-table tbody tr td:first-child", text: "Pagination event 02"
    assert_select ".events-table tbody tr td:first-child", text: "Pagination event 01"
    assert_select ".events-table tbody tr", count: 2
  end

  test "statements use exactly two shared navigators and preserve batch page scope" do
    get statements_path, params: { source: sources(:one).id, event_state: "all", per_page: 1 }
    assert_response :success
    assert_select ".harmonized-table-pagination", 2
    assert_select ".pagination", 2
    href = pagination_link("a.next_page")
    assert_query href, "source" => sources(:one).id.to_s, "event_state" => "all", "per_page" => "1", "page" => "2"
    get href
    assert_response :success
    assert_select ".statements-table tbody tr", count: 1
    assert_select "details.statements-batch-actions input[name='page'][value='2']", 1
    assert_select "details.statements-batch-actions input[name='per_page'][value='1']", 1
  end

  test "source report page size links preserve the source and date filters" do
    get source_reports_path(source_id: sources(:one).id), params: { startDate: "2018-01-01", endDate: "2035-01-01" }
    assert_response :success
    assert_select ".harmonized-table-pagination", 2
    href = pagination_link("a[data-page-size='50']")
    assert_query href, "source_id" => sources(:one).id.to_s, "startDate" => "2018-01-01", "endDate" => "2035-01-01",
                       "per_page" => "50"
    get href
    assert_response :success
  end

  test "an unpaginated webpage list does not acquire pagination controls" do
    get webpages_path, params: { seedurl: "one" }
    follow_redirect! if response.redirect?
    assert_response :success
    assert_select ".harmonized-table-pagination", 0
  end

  test "empty catalog displays zero matching records without navigation" do
    get properties_path, params: { term: "no-such-pagination-property" }
    assert_response :success
    assert_select ".harmonized-table-pagination-summary", text: /Showing 0 of 0 matching records/, count: 2
    assert_select ".harmonized-table-pagination a.next_page", 0
    assert_select ".harmonized-table-pagination a[data-show-all]", 0
  end

  private

  def pagination_link(selector, label = nil)
    nodes = css_select(".harmonized-table-pagination[data-position='top'] #{selector}")
    node = label ? nodes.find { |link| link.text.strip == label } : nodes.first
    assert node, "Expected pagination link #{selector} #{label}"
    node["href"]
  end

  def property_ids
    css_select(".properties-table tbody tr td:first-child").map { |cell| cell.text.to_i }
  end

  def query_params(href)
    Rack::Utils.parse_nested_query(URI.parse(href).query)
  end

  def assert_query(href, expected)
    actual = query_params(href)
    expected.each { |key, value| assert_equal value, actual[key], "query parameter #{key}" }
  end
end
