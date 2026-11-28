require "test_helper"

class ResourceLists::MeridianQaIdentityReconciliationTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  def cards
    { "read_only" => true, "grouped_node_identities" => {
      "2811" => { "entries" => [
        { "language" => "en", "url" => "https://meridiancentrepointe.com/en/christmas-carol" },
        { "language" => "fr", "url" => "https://meridiancentrepointe.com/fr/conte-de-noel" }
      ] }
    } }
  end

  def baseline(pages)
    { "website" => { "seedurl" => "meridiancentrepointetest-com" },
      "read_only" => true, "existing_event_webpage_identities" => pages }
  end

  def existing(language, url, uri)
    { "language" => language, "url" => url, "rdf_uri" => uri, "webpage_id" => language == "en" ? 10 : 11 }
  end

  test "reuses consistent bilingual QA identity in preview without import" do
    existing_pages = [
      existing("en", "https://meridiancentrepointe.com/en/christmas-carol", "http://kg.footlight.io/resource/meridiancentrepointetest-com_a"),
      existing("fr", "https://meridiancentrepointe.com/fr/conte-de-noel", "http://kg.footlight.io/resource/meridiancentrepointetest-com_a")
    ]
    result = ResourceLists::MeridianQaIdentityReconciliation.call(cards: cards, baseline: baseline(existing_pages))
    assert_equal({ "existing_bilingual_identity_consistent" => 1 }, result[:by_kind])
    assert_equal false, result[:import_authorized]
    assert_equal 0, result[:rdf_minted]
  end

  test "different existing RDF identities cannot be silently joined" do
    existing_pages = [
      existing("en", "https://meridiancentrepointe.com/en/christmas-carol", "footlight:meridiancentrepointetest-com_a"),
      existing("fr", "https://meridiancentrepointe.com/fr/conte-de-noel", "footlight:meridiancentrepointetest-com_b")
    ]
    result = ResourceLists::MeridianQaIdentityReconciliation.call(cards: cards, baseline: baseline(existing_pages))
    assert_equal "conflicting_existing_qa_identities", result[:decisions].sole[:kind]
    assert_nil result[:decisions].sole[:existing_rdf_uri]
  end

  test "no existing pages is unapproved new bilingual identity" do
    result = ResourceLists::MeridianQaIdentityReconciliation.call(cards: cards, baseline: baseline([]))
    assert_equal "new_bilingual_identity_needs_approval", result[:decisions].sole[:kind]
  end

  test "French-only node is incomplete even if existing" do
    input = cards
    input["grouped_node_identities"]["2811"]["entries"].shift
    result = ResourceLists::MeridianQaIdentityReconciliation.call(cards: input, baseline: baseline([]))
    assert_equal "unverified_language_coverage", result[:decisions].sole[:kind]
  end
end
