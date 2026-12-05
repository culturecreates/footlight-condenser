require "test_helper"

class PlaceSelectionPolicyTest < ActionView::TestCase
  tests StatementsHelper

  def hit(id, confirmed: true, name: "Shared Venue", score: 1)
    { "id" => id, "name" => name, "match" => confirmed, "score" => score }
  end

  test "only boolean server-confirmed Places survive even when a false candidate has the exact name and highest score" do
    candidates = [hit("K-high", confirmed: false, score: 100),
      hit("K-missing").except("match"), hit("K-string", confirmed: "true"), hit("K-yes", score: 20)]
    expects(:fetch_cckg_hits).with("Shared Venue", "Place", nil, false).returns(candidates)
    assert_equal({ data: [["Shared Venue", "http://kg.artsdata.ca/resource/K-yes"]] }, search_cckg("Shared Venue", "Place"))
  end

  test "a sole exact-name score-only or false Place remains unresolved" do
    [hit("K-one", confirmed: false, score: 100), hit("K-one").except("match")].each do |candidate|
      expects(:fetch_cckg_hits).returns([candidate])
      assert_equal({ data: [] }, search_cckg("Shared Venue", "Place"))
    end
  end

  test "ambiguous confirmed geographical alternatives remain alternatives without a score winner" do
    page = webpages(:four)
    page.website.stubs(:province).returns(nil)
    candidates = [hit("K-montreal", score: 10), hit("K-sudbury", score: 99), hit("K-montreal", score: 10)]
    expects(:fetch_cckg_hits).with("Shared Venue", "Place", page, false).returns(candidates)
    assert_equal({ data: [["Shared Venue", "http://kg.artsdata.ca/resource/K-montreal"],
      ["Shared Venue", "http://kg.artsdata.ca/resource/K-sudbury"]] }, search_cckg("Shared Venue", "Place", page))
  end

  test "province-constrained requests still require confirmation from the scoped result" do
    page = webpages(:four)
    page.website.stubs(:province).returns("QC")
    HTTParty.expects(:get).with do |url|
      payload = JSON.parse(CGI.unescape(url.split("queries=").last))
      payload.dig("q0", "properties") == [{ "pid" => "schema:address/schema:addressRegion", "v" => "QC" }]
    end.returns("q0" => { "result" => [hit("K-montreal"), hit("K-sudbury", confirmed: false, score: 100)] })
    assert_equal({ data: [["Shared Venue", "http://kg.artsdata.ca/resource/K-montreal"]] }, search_cckg("Shared Venue", "Place", page))
  end

  test "Place Search Exceptions filter confirmed results without leaking exceptions from other classes" do
    SearchException.create!(rdfs_class: rdfs_classes(:place), name: "Excluded Venue")
    SearchException.create!(rdfs_class: rdfs_classes(:person), name: "Shared Venue")
    expects(:fetch_cckg_hits).returns([hit("K-excluded", name: "Excluded Venue"), hit("K-kept")])
    assert_equal({ data: [["Shared Venue", "http://kg.artsdata.ca/resource/K-kept"]] }, search_cckg("Shared Venue", "Place"))
  end

  test "selected local Places retain identity and reviewed values without an external request" do
    local = statements(:three)
    local.source.update!(selected: true)
    local.update!(manual: true, selected_individual: true)
    before = local.reload.attributes
    identity = local.webpage.rdf_uri
    HTTParty.expects(:get).never
    assert_equal [local.cache, "Place", [local.cache, "http://kg.artsdata.ca/resource/K11-11"]],
      search_everywhere(local.cache, "Place", webpages(:one))
    assert_equal before, local.reload.attributes
    assert_equal identity, local.webpage.reload.rdf_uri
  end

  test "unavailable HTTP reconciliation produces a structured abort instead of an empty successful lookup" do
    stubs(:search_condenser).returns(data: [])
    HTTParty.expects(:get).returns(Struct.new(:code).new(503))
    result = search_everywhere("Shared Venue", "Place")
    assert_equal "abort_update", result.first
    assert_equal "LinkedDataLookupError", result.second[:error_type]
    assert_equal "Place", result.second[:expected_class]
  end

  test "production local lookup retains Montreal and Sudbury homonyms despite current website geography" do
    query = "Place des Arts"
    local = statements(:three)
    local.source.update!(selected: true)
    local.webpage.website.update!(province: "QC", city: "Montréal")
    local.update!(cache: query, manual: true, selected_individual: true)
    other_site = Website.create!(name: "Sudbury venue", seedurl: "sudbury-local", province: "ON", city: "Sudbury")
    other_page = other_site.webpages.create!(url: "https://example.org/sudbury", language: "en",
      rdf_uri: "urn:place:sudbury", rdfs_class: rdfs_classes(:place))
    other_source = other_site.sources.create!(property: local.source.property, selected: true, language: "en", algorithm_value: "manual=Place des Arts")
    other = other_page.statements.create!(source: other_source, cache: query, status: "ok", manual: true, selected_individual: true)
    before = [local, other].map { |statement| statement.reload.attributes }
    identities = [local.webpage, other_page].map(&:rdf_uri)
    HTTParty.expects(:get).never
    result = search_everywhere(query, "Place", local.webpage)
    assert_equal [query, "Place"], result.first(2)
    assert_equal [[query, "http://kg.artsdata.ca/resource/K11-11"], [query, "urn:place:sudbury"]].sort, result.drop(2).sort
    assert_equal before, [local, other].map { |statement| statement.reload.attributes }
    assert_equal identities, [local.webpage, other_page].map { |record| record.reload.rdf_uri }
    # Characterize the inherited policy, without blessing a geographical winner.
    SearchException.create!(rdfs_class: rdfs_classes(:place), name: query)
    assert_empty search_condenser(query, "Place")[:data]
  end

  test "malformed reconciliation result lists fail closed with structured evidence" do
    stubs(:search_condenser).returns(data: [])
    [{ "result" => "not-a-list" }, { "error" => "backend unavailable" }].each do |response|
      HTTParty.expects(:get).returns(response)
      result = search_everywhere("Shared Venue", "Place")
      assert_equal "abort_update", result.first
      assert_equal "LinkedDataLookupError", result.second[:error_type]
    end
  end

  test "failed Place reconciliation preserves saved cache selection and RDF identity" do
    statement = statements(:four)
    statement.source.update!(property: properties(:seven), algorithm_value: "manual=Shared Venue")
    cache = ["Reviewed venue", "Place", ["Reviewed venue", "http://kg.artsdata.ca/resource/K-existing"]].to_json
    statement.update!(cache: cache, status: "ok", manual: false, selected_individual: true)
    before = statement.attributes.slice("cache", "status", "manual", "selected_individual", "cache_refreshed")
    identity = statement.webpage.rdf_uri
    stubs(:run_dsl).returns(["Shared Venue"])
    stubs(:search_condenser).returns(data: [])
    HTTParty.expects(:get).returns(Struct.new(:code).new(503))
    result = refresh_statement_helper(statement)
    assert_includes result[:errors].join, "LinkedDataLookupError"
    assert_equal before, statement.reload.attributes.slice(*before.keys)
    assert_equal identity, statement.webpage.reload.rdf_uri
  end

  test "manually reviewed Place Statements remain authoritative without executing any lookup" do
    statement = statements(:four)
    statement.update!(manual: true, selected_individual: true)
    before = statement.reload.attributes
    identity = statement.webpage.rdf_uri
    expects(:run_dsl).never
    HTTParty.expects(:get).never
    result = refresh_statement_helper(statement)
    assert_not result[:saved]
    assert_equal before, statement.reload.attributes
    assert_equal identity, statement.webpage.reload.rdf_uri
  end
end
