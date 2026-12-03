require "test_helper"

class ResourceLists::PairedEventBatchAuditTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  EN1 = "https://example.org/en/one"
  EN2 = "https://example.org/en/two"
  FR1 = "https://example.org/fr/un"
  FR2 = "https://example.org/fr/deux"

  def pair(en, fr)
    { urls: { en: en, fr: fr } }
  end

  def html(lang, other)
    "<html lang='#{lang}'><head><title>Event</title>" \
      "<link rel='alternate' hreflang='#{lang == 'en' ? 'fr' : 'en'}' href='#{other}'></head>" \
      "<body><a href='/events'>Events</a><a href='/tickets'>Tickets</a></body></html>"
  end

  test "without event HTML existing pairing stays unaudited, not verified" do
    result = ResourceLists::PairedEventBatchAudit.call(pairs: [pair(EN1, FR1)])
    assert_equal "incomplete", result.status
    assert_equal "not_audited", result.pairs.first[:status]
  end

  test "reciprocal metadata can verify an explicit pair without image keys" do
    result = ResourceLists::PairedEventBatchAudit.call(
      pairs: [pair(EN1, FR1)], html_by_url: { EN1 => html("en", FR1), FR1 => html("fr", EN1) })
    assert_equal "verified", result.status, result.pairs.inspect
    assert_equal "verified_reciprocal_links", result.pairs.first[:status]
  end

  test "same English URL assigned to multiple French URLs is conflict regardless of metadata" do
    result = ResourceLists::PairedEventBatchAudit.call(
      pairs: [pair(EN1, FR1), pair(EN1, FR2)], html_by_url: { EN1 => html("en", FR1), FR1 => html("fr", EN1) })
    assert_equal "conflict", result.status
    assert_equal %w[conflict conflict], result.pairs.map { |row| row[:status] }
    assert result.pairs.all? { |row| row[:reasons].include?("duplicate_counterpart_assignment") }
  end

  test "same French URL assigned to multiple English URLs is also conflict" do
    result = ResourceLists::PairedEventBatchAudit.call(pairs: [pair(EN1, FR1), pair(EN2, FR1)])
    assert_equal "conflict", result.status
    assert_equal 2, result.pairs.count { |row| row[:status] == "conflict" }
  end

  test "explicit contradictory link is a conflict in batch report" do
    result = ResourceLists::PairedEventBatchAudit.call(
      pairs: [pair(EN1, FR1)], html_by_url: { EN1 => html("en", FR2), FR1 => html("fr", EN1) })
    assert_equal "conflict", result.status
    assert_includes result.pairs.first[:reasons], "en:counterpart_mismatch"
  end

  test "missing or malformed bilingual entries fail closed" do
    assert_raises(ArgumentError) { ResourceLists::PairedEventBatchAudit.call(pairs: [{ urls: { en: EN1 } }]) }
    assert_raises(ArgumentError) { ResourceLists::PairedEventBatchAudit.call(pairs: [{ urls: { en: EN1, fr: "" } }]) }
  end

  test "empty batch is not verified" do
    result = ResourceLists::PairedEventBatchAudit.call(pairs: [])
    assert_equal "incomplete", result.status
    assert_empty result.pairs
  end

  test "one malformed URL does not discard other pair audits" do
    result = ResourceLists::PairedEventBatchAudit.call(pairs: [
      pair("javascript:alert(1)", FR1), pair(EN2, FR2)
    ], html_by_url: {
      FR1 => html("fr", EN1), EN2 => html("en", FR2), FR2 => html("fr", EN2)
    })
    assert_equal "incomplete", result.status
    assert_equal "unverified", result.pairs.first[:status]
    assert_includes result.pairs.first[:reasons], "invalid_pair_urls"
    assert_equal "verified_reciprocal_links", result.pairs.last[:status]
  end
end
