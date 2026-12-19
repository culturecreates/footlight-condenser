require "test_helper"

class Health::ArtsdataAccountingTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  test "classifies observed historical and newer production categories independently" do
    examples = {
      "DataID created: x" => ["dataset_registration", "recorded"],
      "Artsdata pre-import SPARQLs result: {:code=>204}" => ["pre_import", "passed"],
      "Passed SHACL" => ["shacl_callback", "passed"],
      "Failed SHACL with 2 violations" => ["shacl_callback", "failed"],
      "Found 1 invalid triples in graph. Percent-encoding their URIs: []" => ["invalid_triples", "correction_reported"],
      "Found 1 invalid triples in graph: []" => ["invalid_triples", "reported"],
      "Artsdata import result: {:code=>422}" => ["import_callback", "not_confirmed"],
      "Artsdata import result: {:code=>504}" => ["import_callback", "not_confirmed"],
      "Artsdata import result: {:code=>204}" => ["import_callback", "passed"],
      'Artsdata provenance data added. {:code=>204, :message=>""}' => ["provenance", "passed"],
      'Artsdata post import SPARQLs result: {:code=>204, :msg=>"Failed SPARQLs: "}' => ["post_import_callback", "passed"],
      'Artsdata post import SPARQLs result: {:code=>500, :msg=>"Failed SPARQLs: x"}' => ["post_import_callback", "failed"],
      "Relinked core events whose URI changed in graph" => ["core_event_relink", "reported"],
      "Unlinked core event series whose URI is now a single event in graph" => ["core_series_unlink", "reported"],
      "Auto-refresh requested for all entities in graph" => ["auto_refresh", "requested"],
      "Minting requested for all entities in graph" => ["minting", "requested"],
      "New callback format" => ["unclassified", "unverified"]
    }
    examples.each { |body, expected| assert_equal expected, Health::ArtsdataMessage.classify(body).values_at(:stage, :outcome), body }
  end

  test "retained messages reconcile exactly and repeated nodes and triples are not repeated resources" do
    site = Website.create!(name: "Co-motion Laval", seedurl: "co-motion-ca", default_language: "fr")
    other = Website.create!(name: "Other", seedurl: "other-accounting", default_language: "fr")
    as_of = Time.current
    shacl = "Failed SHACL with 2 violations in shapes: http://kg.artsdata.ca/shacl/NameSh for nodes: http://kg.footlight.io/resource/a, http://kg.footlight.io/resource/a"
    ["0xa1", "0xb2"].each do |address|
      Message.create!(artifact: site.seedurl, created_at: as_of - 1.hour, message: shacl)
      Message.create!(artifact: site.seedurl, created_at: as_of - 1.hour,
        message: "Found 1 invalid triples in graph. Percent-encoding their URIs: [#&lt;RDF::Statement:#{address}(&lt;http://example.org/a&gt; &lt;http://schema.org/sameAs&gt; &lt;http://example.org/b&gt; .)&gt;]")
    end
    Message.create!(artifact: site.seedurl, created_at: as_of - 2.hours, message: "Artsdata import result: {:code=>422}")
    latest = Message.create!(artifact: site.seedurl, created_at: as_of - 1.hour, message: "Artsdata import result: {:code=>204}")
    Message.create!(artifact: site.seedurl, created_at: as_of, message: "Unknown callback")
    Message.create!(artifact: site.seedurl, created_at: as_of - 31.days, message: "Passed SHACL")
    Message.create!(artifact: "unmapped-artifact", created_at: as_of, message: "Passed SHACL")
    report = Health::ArtsdataAccounting.call(websites: [other, site], as_of: as_of)
    row = report[:rows].first
    assert_equal site.seedurl, row[:artifact]
    assert_equal 7, report[:messages]
    assert_equal 7, report[:counts].values.sum
    assert_equal 7, report[:outcomes].values.sum
    assert_equal 4, row[:violations]
    assert_equal 2, row[:latest]["shacl_callback"][:violations]
    assert_equal 1, row[:latest]["shacl_callback"][:referenced_nodes]
    assert_equal 1, row[:distinct_referenced_nodes]
    assert_equal 1, row[:distinct_parsed_triples]
    assert_equal 0, row[:incomplete_triple_messages]
    assert_equal latest.id, row[:latest]["import_callback"][:id]
    assert_equal 1, row[:counts]["unclassified"]
    assert_equal 0, report[:rows].last[:messages]
    refute report[:complete_history]
  end
  test "historical totals retain old callbacks without replacing current version findings" do
    site = Website.create!(name: "Versioned accounting", seedurl: "versioned-accounting", default_language: "en")
    old, current = %w[old new].map do |version|
      Distillator::Publication.create!(website: site, artifact: site.seedurl, version: version,
        dataset_uri: "http://kg.artsdata.ca/databus/culture-creates/footlight/#{site.seedurl}/#{version}#Dataset",
        download_url: "https://example.org/#{version}.json", sha256: "a" * 64, byte_size: 2, eligible_event_count: 0,
        conversion_exclusion_count: 0, emitted_event_node_count: 0, submission_attempted_at: Time.current)
    end
    failed = Message.create!(artifact: site.seedurl, publication: current, message: "Artsdata import result: {:code=>422}")
    Message.create!(artifact: site.seedurl, publication: old, message: "Artsdata import result: {:code=>204}")
    report = Health::ArtsdataAccounting.call(websites: [site])
    row = report[:rows].sole
    assert_equal 2, row[:messages]
    assert_equal 1, row[:outcomes]["import_callback:passed"]
    assert_equal failed.id, row[:latest]["import_callback"][:id]
    assert_equal current.dataset_uri, row.dig(:publication, :dataset_uri)
  end

end
