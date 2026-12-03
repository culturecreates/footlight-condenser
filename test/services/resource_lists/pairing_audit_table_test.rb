# frozen_string_literal: true

require "test_helper"

class PairingAuditTableTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  FakeComparison = Struct.new(:rows, :mode, keyword_init: true)

  def item(language, number, rdf_uri: nil, title: nil)
    { url: "https://example.org/#{language}/event-#{number}", page: "page-1",
      position: number, metadata: { rdf_uri: rdf_uri, title: title } }
  end

  def comparison(rows, mode: "keyed")
    FakeComparison.new(rows: rows, mode: mode)
  end

  test "large audits are bounded and filters do not mutate the canonical rows" do
    rows = (1..125).map do |n|
      { index: n, key: "key-#{n}", status: "candidate_pair",
        en: [item("en", n)], fr: [item("fr", n)] }
    end
    rows[24][:fr] = []
    rows[70][:status] = "ambiguous"
    baseline = rows.deep_dup
    source = comparison(rows)
    first = ResourceLists::PairingAuditTable.call(comparison: source)
    third = ResourceLists::PairingAuditTable.call(comparison: source, page: "3")
    missing = ResourceLists::PairingAuditTable.call(comparison: source, filter: "missing")
    ambiguous = ResourceLists::PairingAuditTable.call(comparison: source, filter: "ambiguous")
    assert_equal 50, first.rows.size
    assert_equal [50, 51, 25], [first.rows.size,
      ResourceLists::PairingAuditTable.call(comparison: source, page: 2).rows.first[:index], third.rows.size]
    assert_equal 3, third.total_pages
    assert_equal 25, missing.rows.first[:index]
    assert_equal 1, missing.filtered_count
    assert_equal 71, ambiguous.rows.first[:index]
    assert_equal 125, source.rows.length
    assert_equal "ambiguous", source.rows[70][:status]
    assert_equal "candidate_pair", source.rows[0][:status]
    assert_equal [], source.rows[24][:fr]
    assert_equal baseline, source.rows
  end

  test "search includes URL title and RDF identity and doesn't fabricate metadata" do
    rows = [
      { index: 1, key: "one", status: "candidate_pair",
        en: [item("en", 1, title: "Dancing tonight", rdf_uri: "urn:dance")],
        fr: [item("fr", 1, rdf_uri: "urn:dance")] },
      { index: 2, key: "two", status: "candidate_pair",
        en: [item("en", 2)], fr: [item("fr", 2)] }
    ]
    %w[Dancing urn:dance event-1].each do |value|
      result = ResourceLists::PairingAuditTable.call(comparison: comparison(rows), query: value)
      assert_equal 1, result.filtered_count
    end
    assert_equal 0, ResourceLists::PairingAuditTable.call(comparison: comparison(rows), query: "nonexistent").filtered_count
    assert_nil rows.last[:en].first[:metadata][:title]
  end

  test "stored identity disagreements are visible without asserting a natural positional pairing" do
    rows = [{ index: 1, key: nil, status: "visual_only",
      en: [item("en", 1, rdf_uri: "urn:en")],
      fr: [item("fr", 1, rdf_uri: "urn:fr")] }]
    result = ResourceLists::PairingAuditTable.call(comparison: comparison(rows, mode: "natural"),
      filter: "identity_conflicts")
    assert_equal 0, result.filtered_count
    all = ResourceLists::PairingAuditTable.call(comparison: comparison(rows, mode: "natural"))
    assert_equal 0, all.issue_counts.fetch("needs_review")
    assert_equal 0, all.issue_counts.fetch("identity_conflicts")
    assert_equal 1, all.issue_counts.fetch("positions_compared")
    assert_equal 1, all.issue_counts.fetch("position_differences")
    assert all.rows.first[:position_difference]
    assert_empty all.rows.first[:review_flags]
    assert_equal "visual_only", rows.first[:status]
  end

  test "natural positions without matching RDF identity evidence are never presented as pairing problems" do
    rows = [
      { index: 1, key: nil, status: "visual_only", en: [item("en", 1)], fr: [] },
      { index: 2, key: nil, status: "visual_only", en: [item("en", 2)], fr: [item("fr", 2)] }
    ]
    source = comparison(rows, mode: "natural")
    table = ResourceLists::PairingAuditTable.call(comparison: source)
    assert_equal 0, table.issue_counts.fetch("needs_review")
    assert_equal 0, table.issue_counts.fetch("missing")
    assert_equal 0, table.issue_counts.fetch("identity_conflicts")
    assert_equal 0, table.issue_counts.fetch("positions_compared")
    assert_equal 0, table.issue_counts.fetch("position_differences")
    assert_equal 0, ResourceLists::PairingAuditTable.call(comparison: source, filter: "needs_review").filtered_count
    assert_equal 0, ResourceLists::PairingAuditTable.call(comparison: source, filter: "missing").filtered_count
    assert_equal 0, ResourceLists::PairingAuditTable.call(comparison: source, filter: "identity_conflicts").filtered_count
    assert_equal 2, CSV.parse(table.csv).length - 1
  end

  test "CSV includes only filtered rows and protects operator spreadsheet from formulas" do
    rows = [
      { index: 1, key: "safe", status: "candidate_pair",
        en: [item("en", 1, title: "=IMPORTXML(1)")], fr: [item("fr", 1)] },
      { index: 2, key: "other", status: "unkeyed", en: [item("en", 2)], fr: [] }
    ]
    audit = ResourceLists::PairingAuditTable.call(comparison: comparison(rows), filter: "missing")
    csv = CSV.parse(audit.csv)
    assert_equal ResourceLists::PairingAuditTable::CSV_HEADER, csv.first
    assert_equal 2, csv.size
    assert_equal "other", csv.last[2]
    all = CSV.parse(ResourceLists::PairingAuditTable.call(comparison: comparison(rows)).csv)
    assert_equal "'=IMPORTXML(1)", all[1][4]
  end

  test "invalid page and unknown filter are harmless" do
    rows = [{ index: 1, key: nil, status: "visual_only", en: [item("en", 1)], fr: [item("fr", 1)] }]
    result = ResourceLists::PairingAuditTable.call(comparison: comparison(rows), page: "garbage", filter: "whatever")
    assert_equal 1, result.page
    assert_equal "all", result.filter
  end
end
