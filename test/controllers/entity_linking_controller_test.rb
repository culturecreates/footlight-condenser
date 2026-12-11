require "test_helper"

class EntityLinkingControllerTest < ActionDispatch::IntegrationTest
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  test "opens a read-only backlog from Website Health and exposes evidence as JSON" do
    @site.update!(city: "Lavaltrie", province: "QC")
    page = health_event(1)
    statement = page.statements.find_by!(source: @sources.fetch(@location_property))
    statement.update_columns(cache: ["Église Saint-Antoine", "Place"].to_json, status: "missing")
    before = Statement.order(:id).pluck(:id, :cache, :status, :updated_at)
    get website_health_path(@site)
    assert_response :success
    assert_select "a[href='#{website_entity_linking_path(@site)}']", text: "Entity linking"
    get website_entity_linking_path(@site)
    assert_response :success
    assert_select "#entity-backlog", text: /Lavaltrie, QC/
    assert_select "tr[data-entity-backlog-kind='unlinked']", text: /Église Saint-Antoine/
    assert_select "a[href='#{statement_path(statement)}']"
    get website_entity_linking_path(@site, format: :json)
    assert_response :success
    assert_equal 1, JSON.parse(response.body).fetch("affected_events")
    get places_website_entity_linking_path(@site)
    assert_response :success
    assert_select 'h1', text: 'Portfolio Place quality'
    assert_match 'QA copies excluded', response.body
    get places_website_entity_linking_path(@site, format: :json)
    assert_response :success
    assert_equal 'maintenance_not_incidents', JSON.parse(response.body).fetch('purpose')
    assert_equal before, Statement.order(:id).pluck(:id, :cache, :status, :updated_at)
  end
  test "search is explicit and rejects incompatible property and class" do
    @site.update!(city: "Lavaltrie", province: "QC")
    EntityLinking::Search.expects(:call).never
    get search_website_entity_linking_path(@site, property: "Location", query: "Central")
    assert_response :success
    assert_select "input[name='city'][value='Lavaltrie']"
    get search_website_entity_linking_path(@site, property: "Location", entity_class: "Person", query: "Central", search: 1)
    assert_response :bad_request
  end

  test "optional performers remain collapsed and report has separate property counts" do
    page = health_event(1)
    property = Property.create!(rdfs_class: @event_class, label: "Performed by", uri: "http://schema.org/performer", expected_class: "Organization", value_datatype: "xsd:anyURI")
    source = @site.sources.create!(property: property, selected: true, language: "", algorithm_value: "manual=unused")
    page.statements.create!(source: source, cache: ["Show title", "Organization"].to_json, status: "ok", manual: true, selected_individual: true)
    get website_entity_linking_path(@site)
    assert_response :success
    assert_select "details[data-entity-enrichment='Performed by']:not([open])", text: /optional enrichment/
    assert_select "a[href*='entity_linking/search']", text: "Show title"
    get website_entity_linking_path(@site, format: :json)
    assert_equal 1, JSON.parse(response.body).dig("by_property", "Performed by", "events")
    assert_equal 0, JSON.parse(response.body).dig("by_property", "Location", "events")
  end
end
