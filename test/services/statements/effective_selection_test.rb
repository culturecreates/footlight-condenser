require "test_helper"

class Statements::EffectiveSelectionTest < ActiveSupport::TestCase
  setup do
    @site = websites(:one)
    @site.update!(default_language: "fr")
    @event = RdfsClass.find_or_create_by!(name: "Event")
    @page_fr = @site.webpages.create!(url: "https://example.org/fr/event", rdf_uri: "footlight:effective-event", language: "fr", rdfs_class: @event, archive_date: 1.year.from_now)
    @page_en = @site.webpages.create!(url: "https://example.org/en/event", rdf_uri: @page_fr.rdf_uri, language: "en", rdfs_class: @event, archive_date: @page_fr.archive_date)
    @prop = Property.create!(label: "Dates", uri: "http://schema.org/startDate", value_datatype: "xsd:dateTime", rdfs_class: @event)
    @source = @site.sources.create!(property: @prop, language: "", selected: true, algorithm_value: "manual=2027-05-01T20:00:00-04:00")
    @fr = @page_fr.statements.create!(source: @source, selected_individual: true, cache: '["2027-05-01T20:00:00-04:00"]', status: "updated")
    @en = @page_en.statements.create!(source: @source, selected_individual: true, cache: @fr.cache, status: "updated")
  end

  test "default-language swap and reversal select one neutral owner without deleting or deselecting history" do
    original = Statement.where(id: [@fr.id, @en.id]).order(:id).map(&:attributes)
    %w[fr en fr].each do |language|
      @site.update!(default_language: language)
      rows = JsonldGenerator.load_uri_statements(@page_fr.rdf_uri)
      assert_equal [language == "fr" ? @fr.id : @en.id], rows.pluck(:id)
      assert_equal original, Statement.where(id: [@fr.id, @en.id]).order(:id).map(&:attributes)
      assert_equal "updated", EventsController.new.website_statements_by_event(@site.seedurl).dig(@page_fr.rdf_uri, "dates", :status)
    end
  end

  test "missing newly selected default-language value cannot hide a successful historical owner" do
    @en.update_columns(status: "missing", cache: "[]")
    @site.update!(default_language: "en")
    assert_equal [@fr.id], JsonldGenerator.load_uri_statements(@page_fr.rdf_uri).pluck(:id)
  end

  test "a manual owner remains authoritative across a default-language swap" do
    @fr.update_columns(manual: true)
    @site.update!(default_language: "en")
    assert_equal [@fr.id], JsonldGenerator.load_uri_statements(@page_fr.rdf_uri).pluck(:id)
  end

  test "contradictory manual owners are retained for review rather than silently resolved" do
    Statement.where(id: [@fr.id, @en.id]).update_all(manual: true)
    assert_raises(Statements::EffectiveSelection::Conflict) { JsonldGenerator.load_uri_statements(@page_fr.rdf_uri) }
    assert_equal 2, Statement.where(id: [@fr.id, @en.id], selected_individual: true, manual: true).count
  end

  test "separately selected sources for one neutral property still surface a real conflict" do
    other = @site.sources.create!(property: @prop, language: "", selected: true, algorithm_value: @source.algorithm_value)
    second = @page_fr.statements.create!(source: other, selected_individual: true, cache: @fr.cache, status: "updated")
    assert_equal [@fr.id, second.id].sort, JsonldGenerator.load_uri_statements(@page_fr.rdf_uri).pluck(:id).sort
    assert_equal "problem", EventsController.new.website_statements_by_event(@site.seedurl).dig(@page_fr.rdf_uri, "dates", :status)
  end

  test "page-specific provenance and other multi-valued properties retain both language records" do
    @prop.update!(label: "Webpage URL", uri: "http://schema.org/mainEntityOfPage", value_datatype: "xsd:string")
    @fr.update_columns(cache: @page_fr.url)
    @en.update_columns(cache: @page_en.url)
    assert_equal [@fr.id, @en.id].sort, JsonldGenerator.load_uri_statements(@page_fr.rdf_uri).pluck(:id).sort
  end
end
