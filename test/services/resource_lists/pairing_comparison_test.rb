# frozen_string_literal: true

require "test_helper"

class ResourceLists::PairingComparisonTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  EN_A = "https://example.org/en/a"
  EN_B = "https://example.org/en/b"
  FR_A = "https://example.org/fr/a"
  FR_B = "https://example.org/fr/b"
  EXPECTED = [%w[en 1], %w[en 2], %w[fr 1], %w[fr 2]].freeze

  def observed(*cards)
    { status: "observed", cards: cards.map { |key, url| { key: key, url: url } }, problems: [] }
  end

  def pages
    { %w[en 1] => observed(["A", EN_A]),
      %w[en 2] => observed(["B", EN_B]),
      %w[fr 1] => observed(["B", FR_B]),
      %w[fr 2] => observed(["A", FR_A]) }
  end

  def compare(mode:, pages: self.pages, expected_pages: EXPECTED, metadata_by_url: {})
    ResourceLists::PairingComparison.call(
      pages: pages, expected_pages: expected_pages, mode: mode, metadata_by_url: metadata_by_url)
  end

  test "natural mode preserves each language's source order without promising a translation" do
    result = compare(mode: :natural)
    assert_equal "comparison_ready", result.status
    assert_equal ["candidate_pair", "candidate_pair"], result.rows.map { |r| r[:status] }
    assert_equal [EN_A, EN_B], result.rows.map { |r| r[:en].first[:url] }
    assert_equal [FR_B, FR_A], result.rows.map { |r| r[:fr].first[:url] }
    assert_equal %w[1 2], result.rows.map { |r| r[:en].first[:page] }
    refute result.inventory_authoritative
    refute result.import_authorized
  end

  test "keyed mode aligns swapped languages without using calendar position" do
    result = compare(mode: :keyed)
    assert_equal "comparison_ready", result.status, result.errors.inspect
    assert_equal %w[A B], result.rows.map { |r| r[:key] }
    assert_equal [EN_A, EN_B], result.rows.map { |r| r[:en].first[:url] }
    assert_equal [FR_A, FR_B], result.rows.map { |r| r[:fr].first[:url] }
    assert result.rows.all? { |row| row[:status] == "candidate_pair" }
    refute result.import_authorized
  end

  test "title and stored RDF URI metadata enrich rows without creating or changing rows" do
    meta = { EN_A => { title: "Festival day one", rdf_uri: "https://kg.example/event/1" },
      FR_A => { "title" => "Festival jour un", "rdf_uri" => "https://kg.example/event/1" } }
    first = compare(mode: :keyed)
    enriched = compare(mode: :keyed, metadata_by_url: meta)
    assert_equal first.rows.map { |row| row[:key] }, enriched.rows.map { |row| row[:key] }
    assert_equal "Festival day one", enriched.rows.first[:en].first[:metadata][:title]
    assert_equal "Festival jour un", enriched.rows.first[:fr].first[:metadata][:title]
    assert_nil enriched.rows.last[:en].first[:metadata][:title]
  end

  test "missing webpage does not remove URL or shift natural row alignment" do
    result = compare(mode: :natural, metadata_by_url: { EN_B => { title: "Known event" } })
    assert_equal 2, result.rows.size
    assert_nil result.rows.first[:en].first[:metadata][:title]
    assert_equal "Known event", result.rows.last[:en].first[:metadata][:title]
  end

  test "ambiguous key expands both language sides instead of inventing positional pairs" do
    source = pages
    source[%w[en 1]][:cards] << { key: "A", url: "https://example.org/en/a-other" }
    source[%w[fr 2]][:cards] << { key: "A", url: "https://example.org/fr/a-other" }
    result = compare(mode: :keyed, pages: source)
    assert_equal "ambiguous", result.rows.find { |row| row[:key] == "A" }[:status]
    assert_equal 2, result.rows.find { |row| row[:key] == "A" }[:en].size
    assert_equal 2, result.rows.find { |row| row[:key] == "A" }[:fr].size
  end

  test "repeated URL on an overlapping calendar page preserves occurrence provenance" do
    source = pages
    source[%w[en 2]][:cards] << { key: "A", url: EN_A }
    result = compare(mode: :keyed, pages: source)
    assert_equal "candidate_pair", result.rows.first[:status]
    assert_equal [{ page: "1", position: 1 }, { page: "2", position: 2 }],
      result.rows.first[:en].first[:occurrences]
  end

  test "unkeyed URLs remain visible and cannot be used for automatic pairing" do
    source = pages
    source[%w[en 1]][:cards][0][:key] = ""
    source[%w[fr 2]][:cards][0][:key] = ""
    result = compare(mode: :keyed, pages: source)
    assert_equal 2, result.rows.count { |row| row[:status] == "unkeyed" }
    assert_equal 1, result.rows.count { |row| row[:status] == "candidate_pair" }
    assert result.rows.none? { |row| row[:key] == "A" }
  end

  test "incomplete capture is clearly unverified with no import authority" do
    source = pages
    source.delete(%w[fr 2])
    result = compare(mode: :natural, pages: source)
    assert_equal "unverified_inventory", result.status
    assert_equal [%w[fr 2]], result.missing_pages
    refute result.import_authorized
  end

  test "missing validation metadata is not a trusted observed page" do
    source = pages
    source[%w[en 1]].delete(:problems)
    result = compare(mode: :keyed, pages: source)
    assert_equal "unverified_inventory", result.status
    assert_includes result.unverified_pages, %w[en 1]
    refute result.import_authorized
  end

  test "zero cards for one language does not prove it is a genuinely empty calendar" do
    source = pages
    source[%w[fr 1]][:cards] = []
    source[%w[fr 2]][:cards] = []
    result = compare(mode: :natural, pages: source)
    assert_equal "unverified_inventory", result.status
    assert_equal ["fr"], result.empty_languages
    assert_equal 2, result.rows.size
    assert result.rows.all? { |row| row[:fr].empty? }
  end

  test "duplicate key identity on same URL is flagged rather than converted to pairing" do
    source = pages
    source[%w[en 2]][:cards] << { key: "A", url: EN_B }
    result = compare(mode: :keyed, pages: source)
    assert_equal "invalid_records", result.status
    assert result.errors.any? { |error| error.start_with?("conflicting_keys_for_url:") }
    refute result.import_authorized
  end

  test "invalid URLs cannot enter a pairing comparison" do
    source = pages
    source[%w[en 1]][:cards][0][:url] = "javascript:alert(1)"
    result = compare(mode: :natural, pages: source)
    assert_equal "invalid_records", result.status
    assert result.errors.any? { |error| error.start_with?("invalid_url: en") }
  end

  test "unexpected extra page is reported even when all expected pages exist" do
    source = pages
    source[%w[fr 3]] = observed(["C", "https://example.org/fr/c"])
    result = compare(mode: :natural, pages: source)
    assert_equal "unverified_inventory", result.status
    assert_equal [%w[fr 3]], result.extra_pages
  end

  test "the caller must provide explicit unique pages in both languages" do
    assert_raises(ArgumentError) { compare(mode: :natural, expected_pages: [%w[en 1]]) }
    assert_raises(ArgumentError) { compare(mode: :unknown) }
  end
  test "natural overlap keeps the first DSL position and every occurrence without shifting later pairs" do
    source = pages
    source[%w[en 2]][:cards] << { key: "A", url: EN_A }
    result = compare(mode: :natural, pages: source)
    assert_equal [EN_A, EN_B], result.rows.map { |row| row[:en].first[:url] }
    assert_equal 2, result.counts["en"]
    assert_equal [{ page: "1", position: 1 }, { page: "2", position: 2 }], result.rows.first[:en].first[:occurrences]
    refute result.import_authorized
  end

end
