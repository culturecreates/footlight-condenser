require "test_helper"

class Health::EntityBacklogTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  def location(page, value, **attributes)
    page.statements.find_by!(source: @sources.fetch(@location_property)).tap do |statement|
      statement.update_columns(cache: value.to_json, **attributes)
    end
  end

  test "groups exact saved names and counts distinct current Event identities without writes" do
    first = health_event(1)
    second = health_event(2)
    a = location(first, ["Garage", "Place"], status: "missing")
    b = location(second, [["Garage", "Place"]], status: "ok")
    location(health_event(3), ["Other - Garage", "Place"])
    location(health_event(4), ["Garage", "Place"], selected_individual: false)
    location(health_event(5, pending: true), ["Garage", "Place"])
    location(health_event(6, dates: false), ["Garage", "Place"])
    before = Statement.order(:id).pluck(:id, :cache, :status, :updated_at)
    report = Health::EntityBacklog.call(website: @site)
    assert_equal 3, report[:affected_events]
    assert_equal ["Garage", "Other - Garage"], report[:groups].map { |group| group[:name] }
    assert_equal [2, 2], report[:groups].first.values_at(:events, :statements)
    assert_equal [a.id, b.id], report[:groups].first[:members].map { |row| row[:statement_id] }
    assert_equal before, Statement.order(:id).pluck(:id, :cache, :status, :updated_at)
  end

  test "distinguishes manual choices deleted links ambiguity and malformed values" do
    uri = "footlight:garage"
    location(health_event(1), [["Garage", "Place"], ["Manually added", "Place", ["Garage", uri]]])
    deleted = location(health_event(2), [["Garage", "Place", ["Garage", uri]], ["Manually deleted", "Place", ["Garage", uri]]])
    multiple = location(health_event(3), ["Garage", "Place", ["Garage", uri], ["Garage", "footlight:other"]])
    protected = location(health_event(4), ["Studio", "Place"], manual: true)
    location(health_event(5), ["abort_update", {"error" => "lookup failed"}])
    location(health_event(6), [])
    report = Health::EntityBacklog.call(website: @site)
    assert_equal 1, report[:unclassified_statements]
    assert_equal 3, report[:affected_statements]
    assert_equal [deleted.id], report[:groups].find { |g| g[:name] == "Garage" && g[:kind] == "unlinked" }[:members].pluck(:statement_id)
    assert_equal [multiple.id], report[:groups].find { |g| g[:kind] == "multiple_links" }[:members].pluck(:statement_id)
    assert_equal 1, report[:groups].find { |g| g[:name] == "Studio" }[:protected_statements]
    assert_equal protected.id, report[:groups].find { |g| g[:name] == "Studio" }[:members].first[:statement_id]
  end

  test "includes protected Person and Organization statements independent of status and exposes partial scope" do
    page = health_event(1)
    [["Performed by", "Person"], ["Organized by", "Organization"]].each do |label, klass|
      property = Property.create!(rdfs_class: @event_class, label: label, uri: "https://example.org/#{klass}", expected_class: klass, value_datatype: "xsd:anyURI")
      source = @site.sources.create!(property: property, language: "", selected: true, algorithm_value: "manual=unused")
      page.statements.create!(source: source, status: "ok", manual: true, selected_individual: true, cache: ["Name", klass].to_json)
    end
    health_event(2)
    report = Health::EntityBacklog.call(website: @site, limit: 1)
    assert_equal false, report[:complete_scope]
    assert_equal [1, 2], report.values_at(:affected_events, :affected_statements)
    assert_equal %w[Organization Person], report[:groups].map { |group| group[:entity_class] }
    assert report[:groups].all? { |group| group[:protected_statements] == 1 }
  end
end
