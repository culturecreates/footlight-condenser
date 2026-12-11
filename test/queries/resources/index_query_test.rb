require "test_helper"

class Resources::IndexQueryTest < ActiveSupport::TestCase
  test "returns resource rows for a seedurl" do
    results = Resources::IndexQuery.call(
      filters: { seedurl: websites(:one).seedurl },
      sort: "rdf_uri",
      direction: "asc",
      page: 1,
      per_page: 50
    )

    assert results.any?
    assert results.all? { |row| row[:rdf_uri].present? }
  end

  test "Resources default operator filter omits old Events but retains other classes and mixed-language identities" do
    website = Website.create!(name: "Resources history site", seedurl: "resource-history-query",
      graph_name: "https://example.org/resource-history-query", default_language: "en")
    event_class = rdfs_classes(:one)
    place_class = rdfs_classes(:place)
    attrs = { website: website, rdfs_class: event_class }
    old = Webpage.create!(**attrs, language: "en", url: "https://example.org/old-only",
      rdf_uri: "footlight:old-only-resource", archive_date: 3.days.ago)
    fresh = Webpage.create!(**attrs, language: "en", url: "https://example.org/active-resource",
      rdf_uri: "footlight:active-resource", archive_date: 4.days.from_now)
    mixed_old = Webpage.create!(**attrs, language: "fr", url: "https://example.org/mixed-fr",
      rdf_uri: "footlight:mixed-resource", archive_date: 3.days.ago)
    mixed_new = Webpage.create!(**attrs, language: "en", url: "https://example.org/mixed-en",
      rdf_uri: mixed_old.rdf_uri, archive_date: 4.days.from_now)
    place = Webpage.create!(website: website, rdfs_class: place_class, language: "en",
      url: "https://example.org/old-place", rdf_uri: "footlight:old-place",
      archive_date: 3.days.ago)

    rows = ->(state) { Resources::IndexQuery.call(filters: { seedurl: website.seedurl, event_state: state },
      sort: "rdf_uri", direction: "asc", page: 1, per_page: 50).map { |row| row[:rdf_uri] } }

    active = rows.call("active")
    assert_includes active, fresh.rdf_uri
    assert_includes active, mixed_new.rdf_uri
    assert_includes active, place.rdf_uri
    assert_not_includes active, old.rdf_uri
    assert_equal 1, active.count(mixed_new.rdf_uri)

    assert_includes rows.call("all"), old.rdf_uri
    assert_includes rows.call("archived"), old.rdf_uri
    assert_not_includes rows.call("archived"), fresh.rdf_uri
    assert_not_includes rows.call("archived"), place.rdf_uri
  end

  test "falls back on invalid sort and direction" do
    results = Resources::IndexQuery.call(
      filters: { seedurl: websites(:one).seedurl },
      sort: "bogus",
      direction: "sideways",
      page: 1,
      per_page: 50
    )

    sorted = results.map { |row| row[:rdf_uri] }
    assert_equal sorted.sort, sorted
  end
end
