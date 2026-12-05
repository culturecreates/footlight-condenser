require "test_helper"

class Webpages::ArchivedEventCleanupTest < ActiveSupport::TestCase
  def make_website(seedurl)
    Website.create!(name: seedurl, seedurl: seedurl, graph_name: "https://example.org/#{seedurl}", default_language: "en")
  end

  def make_page(website:, url:, rdf_uri:, language: "en", archive_date: 4.days.ago, rdfs_class: rdfs_classes(:one))
    Webpage.create!(website: website, url: url, rdf_uri: rdf_uri, language: language,
      rdfs_class: rdfs_class, archive_date: archive_date)
  end

  test "deletes only complete aged RDF identity groups with their Statements" do
    site = make_website("archived-operator-cleanup")
    old_en = make_page(website: site, url: "https://example.org/en/old", rdf_uri: "footlight:old")
    old_fr = make_page(website: site, url: "https://example.org/fr/old", rdf_uri: "footlight:old", language: "fr")
    mismatched_en = make_page(website: site, url: "https://example.org/en/mixed", rdf_uri: "footlight:mixed")
    mismatched_fr = make_page(website: site, url: "https://example.org/fr/mixed",
      rdf_uri: "footlight:mixed", language: "fr", archive_date: 4.days.from_now)
    recent = make_page(website: site, url: "https://example.org/recent", rdf_uri: "footlight:recent",
      archive_date: 12.hours.ago)
    unresolved = make_page(website: site, url: "https://example.org/pending", rdf_uri: "footlight:pending")
    unresolved.update_columns(resource_list_identity_pending: true)
    place = make_page(website: site, url: "https://example.org/place", rdf_uri: "footlight:place",
      rdfs_class: rdfs_classes(:place))
    other_site = make_website("archived-operator-other")
    external = make_page(website: other_site, url: "https://other.example.org/old", rdf_uri: "footlight:old")
    statement = Statement.create!(webpage: old_en, source: sources(:one), cache: "legacy failure", status: "problem")

    assert_equal [old_en.id, old_fr.id].sort,
      Webpages::ArchivedEventCleanup.candidates(website: site).map(&:id).sort
    counts = Webpages::ArchivedEventCleanup.call(website: site)
    assert_equal({ webpages: 2, resources: 1 }, counts)
    assert_not Webpage.exists?(old_en.id)
    assert_not Webpage.exists?(old_fr.id)
    assert_not Statement.exists?(statement.id)
    [mismatched_en, mismatched_fr, recent, unresolved, place, external].each { |page| assert Webpage.exists?(page.id) }
  end
end
