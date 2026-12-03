require "test_helper"

class ResourceLists::ReviewedKeyCollisionResolutionTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  IMAGE = "/cache/725x408/rebel.jpg"
  def pages
    { ["en", 4] => { status: "observed", cards: [
      { key: IMAGE, url: "/en/day-1" }, { key: IMAGE, url: "/en/day-2" },
      { key: "/other.jpg", url: "/en/other" }] },
      ["fr", 4] => { status: "observed", cards: [
        { key: IMAGE, url: "/fr/jour-2" }, { key: IMAGE, url: "/fr/jour-1" },
        { key: "/other.jpg", url: "/fr/autre" }] } }
  end

  def review
    { "resolutions" => [
      { "ambiguous_key" => IMAGE, "event_date" => "2027-11-12",
        "urls" => { "en" => "/en/day-1", "fr" => "/fr/jour-1" } },
      { "ambiguous_key" => IMAGE, "event_date" => "2027-11-13",
        "urls" => { "en" => "/en/day-2", "fr" => "/fr/jour-2" } }
    ] }
  end

  def resolve(data = review)
    ResourceLists::ReviewedKeyCollisionResolution.call(pages: pages,
      collision_evidence: ResourceLists::KeyedCalendarCollisionEvidence.call(pages: pages), review: data)
  end

  test "human-reviewed day keys yield 3 aligned event identities, not 2" do
    resolved = resolve
    assert_equal "reviewed_fixture", resolved[:status], resolved[:errors].inspect
    assert_equal 4, resolved[:reviewed_urls]
    aligned = ResourceLists::KeyedCalendarAlignment.call(streams: resolved[:streams])
    assert aligned.complete?, aligned.errors.inspect
    assert_equal 3, aligned.pairs.size
    assert_equal "/fr/jour-2", aligned.pairs.find { |pair| pair.key.end_with?("2027-11-13") }.urls["fr"]
  end

  test "partial review remains blocked" do
    incomplete = review
    incomplete["resolutions"].pop
    result = resolve(incomplete)
    assert_equal "invalid", result[:status]
    assert_includes result[:errors], "unreviewed_ambiguous_urls"
    assert_nil result[:streams]
  end

  test "unobserved URL cannot be assigned to a colliding key" do
    modified = review
    modified["resolutions"][0]["urls"]["fr"] = "/fr/other-show"
    assert_equal "invalid", resolve(modified)[:status]
  end

  test "same date for distinct collided events is rejected" do
    modified = review
    modified["resolutions"][1]["event_date"] = "2027-11-12"
    assert_includes resolve(modified)[:errors], "derived_key_collision: #{IMAGE}|event_date:2027-11-12"
  end

  test "invalid date format rejected" do
    modified = review
    modified["resolutions"][0]["event_date"] = "2027-11-99"
    assert_equal "invalid", resolve(modified)[:status]
  end
end
