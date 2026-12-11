require "test_helper"

class EntityLinking::SearchTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  def search(provider: "Footlight", entity_class: "Place", query: "Central", city: "", province: "")
    EntityLinking::Search.call(provider: provider, entity_class: entity_class, query: query,
      city: city, province: province, artsdata_url: "https://api.artsdata.ca/recon")
  end

  test "local search keeps homonyms separate and ranks geographic evidence without discarding alternatives" do
    klass = RdfsClass.find_or_create_by!(name: "Place")
    name = Property.create!(rdfs_class: klass, label: "Name", uri: "http://schema.org/name")
    description = Property.create!(rdfs_class: klass, label: "Disambiguating Description", uri: "http://schema.org/disambiguatingDescription")
    sources = [name, description].index_with { |p| @site.sources.create!(property: p, selected: true, language: "", algorithm_value: "manual=unused") }
    ["Québec", "Lavaltrie"].each_with_index do |city, i|
      page = @site.webpages.create!(url: "footlight:central-#{i}", rdf_uri: "footlight:central-#{i}", rdfs_class: klass, language: "fr")
      { name => "Central", description => "#{city}, QC" }.each do |property, cache|
        page.statements.create!(source: sources.fetch(property), cache: cache, status: "ok", selected_individual: true)
      end
    end
    before = Statement.order(:id).pluck(:id, :cache, :updated_at)
    result = search(city: "Lavaltrie", province: "QC")
    assert_equal "completed", result[:status]
    assert_equal %w[footlight:central-1 footlight:central-0], result[:candidates].pluck(:uri)
    assert_equal before, Statement.order(:id).pluck(:id, :cache, :updated_at)
    assert_empty search(query: "%_")[:candidates]
  end

  test "Artsdata structured Place context and unconfirmed candidates are visible for human review" do
    payload = { "q0" => { "result" => [{ "id" => "K1-2", "name" => "Central", "match" => false, "score" => 84 }] } }
    response = Struct.new(:code, :parsed_response).new(200, payload)
    HTTParty.expects(:get).with("https://api.artsdata.ca/recon", query: { queries: { q0: { query: "Central", type: "schema:Place",
      properties: [{ pid: "schema:address/schema:addressRegion", v: "QC" }, { pid: "schema:address/schema:addressLocality", v: "Lavaltrie" }], limit: 50 } }.to_json }, timeout: 10).returns(response)
    result = search(provider: "Artsdata", city: "Lavaltrie", province: "QC")
    assert_equal "completed", result[:status]
    assert_equal false, result[:candidates].first[:match]
    assert_equal "http://kg.artsdata.ca/resource/K1-2", result[:candidates].first[:uri]
  end

  test "Wikidata Person does not inherit geographic restriction and failure is not empty success" do
    response = Struct.new(:code, :parsed_response).new(503, {})
    HTTParty.expects(:get).with(EntityLinking::Search::WIKIDATA_URL, query: { query: "Central", type: "Q5", limit: 50 }, timeout: 10).returns(response)
    assert_equal "failed", search(provider: "Wikidata", entity_class: "Person", city: "Lavaltrie", province: "QC")[:status]
  end
end
