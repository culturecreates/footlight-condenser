require "test_helper"

class ResourceLists::KeyedCalendarCollisionEvidenceTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  test "same image key for different events reports exact page and URL in both languages" do
    pages = {
      ["en", 2] => { status: "observed", cards: [{ key: "/shared.jpg", url: "/en/day-1" }] },
      ["en", 3] => { status: "observed", cards: [{ key: "/shared.jpg", url: "/en/day-2" }] },
      ["fr", 1] => { status: "observed", cards: [{ key: "/shared.jpg", url: "/fr/jour-1" }] },
      ["fr", 4] => { status: "observed", cards: [{ key: "/shared.jpg", url: "/fr/jour-2" }] }
    }
    evidence = ResourceLists::KeyedCalendarCollisionEvidence.call(pages: pages)
    assert_equal ["/shared.jpg"], evidence[:unsafe_keys]
    assert_equal 2, evidence[:key_collisions].size
    assert_equal [2, 3], evidence[:key_collisions].find { |row| row[:language] == "en" }[:entries].map { |row| row[:page] }
    assert_equal ["/fr/jour-1", "/fr/jour-2"], evidence[:key_collisions].find { |row| row[:language] == "fr" }[:urls]
  end

  test "repeated identical URL and key on multiple pages is safe" do
    pages = { ["en", 1] => { status: "observed", cards: [{ key: "/a.jpg", url: "/en/a" }] },
      ["en", 2] => { status: "observed", cards: [{ key: "/a.jpg", url: "/en/a" }] } }
    evidence = ResourceLists::KeyedCalendarCollisionEvidence.call(pages: pages)
    assert_empty evidence[:unsafe_keys]
    assert_equal 2, evidence[:observed_cards_by_language]["en"]
  end

  test "unverified captures do not contribute observations" do
    pages = { ["en", 1] => { status: "observed", cards: [{ key: "/a.jpg", url: "/en/a" }] },
      ["en", 2] => { status: "unverified", cards: [{ key: "/a.jpg", url: "/en/b" }] } }
    evidence = ResourceLists::KeyedCalendarCollisionEvidence.call(pages: pages)
    assert_empty evidence[:key_collisions]
  end
end
