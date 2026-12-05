require "test_helper"

class ResourceLists::KeyedCalendarReviewTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  test "one collision does not hide unrelated bilingual candidate groups" do
    result = ResourceLists::KeyedCalendarReview.call(streams: {
      en: [{ key: "stable", url: "/en/stable" }, { key: "image", url: "/en/day-1" }, { key: "image", url: "/en/day-2" }],
      fr: [{ key: "image", url: "/fr/jour-2" }, { key: "stable", url: "/fr/stable" }, { key: "image", url: "/fr/jour-1" }]
    })
    assert_equal "requires_review", result.status
    assert_equal ["stable"], result.candidates.map(&:key)
    assert_equal "ambiguous", result.groups.find { |group| group.key == "image" }.status
    assert_equal ["/fr/jour-1", "/fr/jour-2"], result.groups.find { |group| group.key == "image" }.urls["fr"]
  end

  test "keyless items are audit targets and not paired by coincidence" do
    result = ResourceLists::KeyedCalendarReview.call(streams: {
      en: [{ key: "", url: "/en/a" }], fr: [{ url: "/fr/a" }]
    })
    assert_equal "requires_review", result.status
    assert_empty result.candidates
    assert_equal 2, result.unkeyed.length
  end

  test "same key URL duplicated across paginated pages is not ambiguity" do
    result = ResourceLists::KeyedCalendarReview.call(streams: {
      en: [{ key: "a", url: "/en/a" }, { key: "a", url: "/en/a" }],
      fr: [{ key: "a", url: "/fr/a" }]
    })
    assert_equal "all_candidates", result.status
    assert_equal ["candidate_pair"], result.groups.map(&:status)
  end

  test "incomplete languages remain unpaired" do
    result = ResourceLists::KeyedCalendarReview.call(streams: {
      en: [{ key: "a", url: "/en/a" }], fr: [] })
    assert_equal "unmatched", result.groups.sole.status
  end

  test "URL mapped to distinct keys contaminates only affected key groups" do
    result = ResourceLists::KeyedCalendarReview.call(streams: {
      en: [{ key: "a", url: "/en/a" }, { key: "b", url: "/en/a" }, { key: "c", url: "/en/c" }],
      fr: [{ key: "a", url: "/fr/a" }, { key: "b", url: "/fr/b" }, { key: "c", url: "/fr/c" }]
    })
    assert_equal "invalid_inputs", result.status
    assert_equal ["c"], result.candidates.map(&:key)
    assert_equal %w[conflicting_url conflicting_url], result.groups.select { |group| group.key != "c" }.map(&:status)
  end

  test "same observed URL with and without key blocks only that group" do
    result = ResourceLists::KeyedCalendarReview.call(streams: {
      en: [{ key: "unstable", url: "/en/one" }, { url: "/en/one" }, { key: "stable", url: "/en/two" }],
      fr: [{ key: "unstable", url: "/fr/un" }, { key: "stable", url: "/fr/deux" }]
    })
    assert_equal "invalid_inputs", result.status
    assert_equal ["stable"], result.candidates.map(&:key)
    assert_equal "conflicting_url", result.groups.find { |group| group.key == "unstable" }.status
    assert_includes result.errors, "mixed_keyed_and_unkeyed_url: en:/en/one"
  end
end
