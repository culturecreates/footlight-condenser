require "test_helper"

class ResourceLists::KeyedPairingValidationTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  EXPECTED = [%w[en 1], %w[en 2], %w[fr 1], %w[fr 2]].freeze
  EN = "https://example.org/en/a"
  FR = "https://example.org/fr/a"

  def pages
    { %w[en 1] => { status: "observed", problems: [], cards: [{ key: "a", url: EN }] },
      %w[en 2] => { status: "observed", problems: [], cards: [{ key: "dup", url: "https://example.org/en/b1" },
        { key: "dup", url: "https://example.org/en/b2" }] },
      %w[fr 1] => { status: "observed", problems: [], cards: [{ key: "dup", url: "https://example.org/fr/b2" },
        { key: "a", url: FR }] },
      %w[fr 2] => { status: "observed", problems: [], cards: [{ key: "dup", url: "https://example.org/fr/b1" }] } }
  end

  def html(lang, opposite)
    "<!doctype html><html lang=\"#{lang}\"><head><title>Event</title>" \
      "<link rel=\"alternate\" hreflang=\"#{lang == 'en' ? 'fr' : 'en'}\" href=\"#{opposite}\"></head>" \
      "<body><nav><a href=\"/\">Home</a></nav><main><h1>Event</h1></main></body></html>"
  end

  test "isolates image collision and retains unaffected candidate without authorization" do
    result = ResourceLists::KeyedPairingValidation.call(pages: pages, expected_pages: EXPECTED)
    assert_equal "requires_review", result[:status]
    assert_equal 1, result[:candidate_count]
    assert_equal "candidate_pair", result[:groups].find { |g| g.key == "a" }.status
    assert_equal "ambiguous", result[:groups].find { |g| g.key == "dup" }.status
    assert_equal false, result[:import_authorized]
    assert_equal false, result[:inventory_authoritative]
  end

  test "optional post-pair event document check independently confirms only explicit reciprocal links" do
    result = ResourceLists::KeyedPairingValidation.call(pages: pages, expected_pages: EXPECTED,
      html_by_url: { EN => html("en", FR), FR => html("fr", EN) })
    assert_equal "verified_reciprocal_links", result[:audited_pairs].fetch("a").status
    assert_equal 1, result[:verified_pair_count]
    assert_equal 0, result[:conflict_count]
    refute result[:import_authorized]
  end

  test "missing page prevents candidate promotion or pair audits" do
    partial = pages
    partial.delete(%w[fr 2])
    result = ResourceLists::KeyedPairingValidation.call(pages: partial, expected_pages: EXPECTED,
      html_by_url: { EN => html("en", FR), FR => html("fr", EN) })
    assert_equal "unverified_inventory", result[:status]
    assert_equal 0, result[:candidate_count]
    assert_empty result[:audited_pairs]
  end

  test "challenged page cannot count as complete inventory" do
    partial = pages
    partial[%w[en 2]][:status] = "unverified"
    result = ResourceLists::KeyedPairingValidation.call(pages: partial, expected_pages: EXPECTED)
    assert_equal "unverified_inventory", result[:status]
    assert_equal 0, result[:candidate_count]
  end

  test "unknown extra page cannot be silently ignored" do
    partial = pages
    partial[%w[en 3]] = { status: "observed", problems: [], cards: [] }
    result = ResourceLists::KeyedPairingValidation.call(pages: partial, expected_pages: EXPECTED)
    assert_equal "unverified_inventory", result[:status]
    assert_equal [%w[en 3]], result[:extra_pages]
  end

  test "one-sided event document evidence is not enough to verify" do
    result = ResourceLists::KeyedPairingValidation.call(pages: pages, expected_pages: EXPECTED,
      html_by_url: { EN => html("en", FR) })
    assert_equal "unverified", result[:audited_pairs].fetch("a").status
    assert_equal 0, result[:verified_pair_count]
  end

  test "complete simple inventory still does not authorize any import" do
    simple = pages
    simple[%w[en 2]][:cards] = []
    simple[%w[fr 1]][:cards] = [{ key: "a", url: FR }]
    simple[%w[fr 2]][:cards] = []
    result = ResourceLists::KeyedPairingValidation.call(pages: simple, expected_pages: EXPECTED)
    assert_equal "candidate_alignment", result[:status]
    assert_equal 1, result[:candidate_count]
    refute result[:import_authorized]
  end

  test "all-observed empty pages cannot count as authoritative candidate alignment" do
    empty = pages.transform_values { |item| item.merge(cards: []) }
    result = ResourceLists::KeyedPairingValidation.call(pages: empty, expected_pages: EXPECTED)
    assert_equal "unverified_inventory", result[:status]
    assert_equal %w[en fr], result[:empty_languages]
    assert_equal 0, result[:candidate_count]
    refute result[:import_authorized]
  end

  test "one completely empty language is unverified even when the other contains valid cards" do
    partial = pages
    partial[%w[fr 1]][:cards] = []
    partial[%w[fr 2]][:cards] = []
    result = ResourceLists::KeyedPairingValidation.call(pages: partial, expected_pages: EXPECTED)
    assert_equal "unverified_inventory", result[:status]
    assert_equal ["fr"], result[:empty_languages]
    assert_equal 0, result[:candidate_count]
  end

  test "observed page missing its validation-problems field is not trusted" do
    incomplete = pages
    incomplete[%w[fr 1]].delete(:problems)
    result = ResourceLists::KeyedPairingValidation.call(pages: incomplete, expected_pages: EXPECTED)
    assert_equal "unverified_inventory", result[:status]
    assert_includes result[:unverified_pages], %w[fr 1]
    assert_equal 0, result[:candidate_count]
  end
end
