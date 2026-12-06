require "test_helper"

class Webpages::PublisherUrlTest < ActiveSupport::TestCase
  def site(seed)
    Website.create!(name: seed, seedurl: seed, graph_name: "https://example.org/#{seed}", default_language: "en")
  end

  def page(website:, url:, rdf_uri:, language: "en")
    Webpage.create!(website: website, url: url, rdf_uri: rdf_uri, language: language, rdfs_class: rdfs_classes(:one))
  end

  test "source pages resolve directly and same-site RDF pages use language-specific publisher counterparts" do
    website = site("publisher-urls-bilingual")
    en = page(website: website, url: "https://placedesarts.com/en/show", rdf_uri: "footlight:show")
    fr = page(website: website, url: "https://placedesarts.com/fr/spectacle", rdf_uri: "footlight:show", language: "fr")
    rdf = page(website: website, url: "http://kg.footlight.io/resource/show", rdf_uri: "footlight:show", language: "fr")

    urls = Webpages::PublisherUrl.for_pages([en, fr, rdf])
    assert_equal en.url, urls[en.id]
    assert_equal fr.url, urls[fr.id]
    assert_equal fr.url, urls[rdf.id]
    assert Webpages::PublisherUrl.publisher_url?(en.url)
    assert_not Webpages::PublisherUrl.publisher_url?(rdf.url)
    assert_not Webpages::PublisherUrl.publisher_url?("https://kg.artsdata.ca/resource/K11-1")
  end

  test "canonical Footlight RDF identities link to publisher pages using the prefixed alias" do
    website = site("publisher-urls-alias")
    source = page(website: website, url: "https://placedesarts.com/en/alias",
      rdf_uri: "footlight:alias", language: "en")
    rdf = page(website: website, url: "http://kg.footlight.io/resource/alias",
      rdf_uri: "http://kg.footlight.io/resource/alias", language: "en")
    assert_equal source.url, Webpages::PublisherUrl.for_pages([rdf])[rdf.id]
  end

  test "RDF-only, unknown and ambiguous publisher identities never invent Preview URLs" do
    website = site("publisher-urls-ambiguous")
    rdf_only = page(website: website, url: "http://kg.footlight.io/resource/rdf-only", rdf_uri: "footlight:rdf-only")
    outside = site("publisher-urls-outside")
    page(website: outside, url: "https://external.example.org/rdf-only", rdf_uri: rdf_only.rdf_uri)
    ambiguous = page(website: website, url: "http://kg.footlight.io/resource/ambiguous", rdf_uri: "footlight:ambiguous")
    page(website: website, url: "https://example.org/en/first", rdf_uri: ambiguous.rdf_uri)
    page(website: website, url: "https://example.org/en/second", rdf_uri: ambiguous.rdf_uri)

    urls = Webpages::PublisherUrl.for_pages([rdf_only, ambiguous])
    assert_nil urls[rdf_only.id]
    assert_nil urls[ambiguous.id]
    assert_not Webpages::PublisherUrl.publisher_url?("javascript:alert(1)")
    assert_not Webpages::PublisherUrl.publisher_url?("http://%")
  end

  test "opaque Webpage URLs never inherit publisher links from a shared RDF identity" do
    website = site("publisher-urls-opaque")
    publisher = page(website: website, url: "https://example.org/en/show", rdf_uri: "footlight:shared")
    opaque = page(website: website, url: "MyString", rdf_uri: publisher.rdf_uri)
    urn = page(website: website, url: "urn:legacy:page", rdf_uri: publisher.rdf_uri)
    malformed = page(website: website, url: "http://%", rdf_uri: publisher.rdf_uri)

    urls = Webpages::PublisherUrl.for_pages([opaque, urn, malformed])
    assert_nil urls[opaque.id]
    assert_nil urls[urn.id]
    assert_nil urls[malformed.id]

    assert Webpages::PublisherUrl.rdf_endpoint_url?("http://kg.footlight.io/resource/shared")
    assert Webpages::PublisherUrl.rdf_endpoint_url?("https://kg.artsdata.ca/resource/K11-11")
    assert_not Webpages::PublisherUrl.rdf_endpoint_url?("https://kg.footlight.io/sparql")
    assert_not Webpages::PublisherUrl.rdf_endpoint_url?("https://kg.footlight.io/resource/")
    assert_not Webpages::PublisherUrl.rdf_endpoint_url?("https://kg.footlight.io.evil.test/resource/shared")
    assert_not Webpages::PublisherUrl.rdf_endpoint_url?("MyString")
  end

  test "pending ResourceList identities do not authorize inferred counterpart URLs" do
    website = site("publisher-urls-pending")
    page(website: website, url: "https://example.org/en/show", rdf_uri: "footlight:pending")
    pending = page(website: website, url: "http://kg.footlight.io/resource/pending", rdf_uri: "footlight:pending")
    pending.update_columns(resource_list_identity_pending: true)

    assert_nil Webpages::PublisherUrl.for_pages([pending])[pending.id]
  end
end
