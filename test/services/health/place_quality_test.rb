require 'test_helper'

class Health::PlaceQualityTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup do
    build_health_site
    @place_class = RdfsClass.find_or_create_by!(name: 'Place')
    @fields = Health::PlaceQuality::FIELDS.to_h do |label|
      property = Property.create!(rdfs_class: @place_class, label: label, uri: "http://schema.org/#{label.delete(' ')}")
      [label, @site.sources.create!(property: property, selected: true, language: '', algorithm_value: 'manual=unused')]
    end
  end

  def place(uri, name: 'Central', city: nil, language: 'fr')
    page = @site.webpages.create!(url: "https://example.org/#{language}/#{uri.split(':').last}", rdf_uri: uri, rdfs_class: @place_class, language: language)
    { 'Name' => name, 'Address Locality' => city }.compact.each do |label, cache|
      page.statements.create!(source: @fields.fetch(label), cache: cache, status: 'ok', selected_individual: true, manual: true)
    end
    page
  end

  def reference(event, uri, deleted: false)
    cache = ['Central', 'Place', ['Central', uri]]
    cache = [cache, ['Manually deleted', 'Place', ['Central', uri]]] if deleted
    event.statements.find_by!(source: @sources.fetch(@location_property)).update_columns(cache: cache.to_json)
  end

  test 'portfolio census deduplicates bilingual identities and references without writes or network' do
    fr = place('footlight:central', city: 'Montréal')
    place('http://kg.footlight.io/resource/central', city: 'Montréal', language: 'en')
    reference(health_event(1, rdf_uri: 'footlight:event'), fr.rdf_uri)
    reference(health_event(2, rdf_uri: 'footlight:event', language: 'en'), fr.rdf_uri)
    reference(health_event(3), fr.rdf_uri, deleted: true)
    old = health_event(4)
    old.statements.find_by!(source: @sources.fetch(@date_property)).update_columns(cache: '["2020-01-01"]')
    reference(old, fr.rdf_uri)
    reference(health_event(5, dates: false), fr.rdf_uri)
    reference(health_event(6, pending: true), fr.rdf_uri)
    before = Statement.order(:id).pluck(:id, :cache, :manual, :updated_at)
    HTTParty.expects(:get).never
    report = Health::PlaceQuality.call(websites: [@site])
    assert_equal 1, report[:place_identities]
    row = report[:places].sole
    assert_equal 1, row[:current_events]
    assert_equal 2, row[:webpage_ids].size
    assert_equal 4, row[:protected_statements]
    assert_includes row[:findings], 'incomplete_address'
    assert_equal before, Statement.order(:id).pluck(:id, :cache, :manual, :updated_at)
  end

  test 'homonyms require locality evidence and invalid or conflicting metadata remains maintenance' do
    place('footlight:montreal', city: 'Montréal')
    place('footlight:sudbury', city: 'Sudbury')
    place('footlight:same-locality', city: 'Montréal')
    unknown = place('footlight:unknown')
    unknown.statements.create!(source: @fields.fetch('Latitude'), cache: 'Infinity', status: 'ok', selected_individual: true)
    rows = Health::PlaceQuality.call(websites: [@site])[:places].index_by { |row| row[:identity] }
    assert_equal ['http://kg.footlight.io/resource/same-locality'], rows.fetch('http://kg.footlight.io/resource/montreal')[:potential_duplicates]
    assert_empty rows.fetch('http://kg.footlight.io/resource/sudbury')[:potential_duplicates]
    assert_empty rows.fetch('http://kg.footlight.io/resource/unknown')[:potential_duplicates]
    assert_includes rows.fetch('http://kg.footlight.io/resource/unknown')[:findings], 'missing_or_invalid_coordinates'
  end

  test 'QA copies are excluded and malformed current Location evidence is reported unknown' do
    place('footlight:real')
    copy = Website.create!(name: 'QA only', seedurl: 'qa-only', default_language: 'fr', test_copy_of_website_id: @site.id)
    copy.webpages.create!(url: 'footlight:qa-place', rdf_uri: 'footlight:qa-place', language: 'fr', rdfs_class: @place_class)
    page = health_event(1)
    page.statements.find_by!(source: @sources.fetch(@location_property)).update_columns(cache: '{broken')
    portfolio = Health::PlaceQuality.call
    assert_includes portfolio[:places].pluck(:identity), 'http://kg.footlight.io/resource/real'
    refute_includes portfolio[:places].pluck(:identity), 'http://kg.footlight.io/resource/qa-place'
    report = Health::PlaceQuality.call(websites: [@site])
    assert_equal 1, report[:place_identities]
    assert_equal 1, report[:unclassified_location_statements]
    assert_equal 0, report[:places].sole[:current_events]
  end

  test 'current-reference intersection counts distinct Events across incomplete Places and keeps historical debt secondary' do
    historical = place('footlight:historical')
    a = place('footlight:a')
    b = place('footlight:b')
    complete = place('footlight:complete', city: 'Montréal')
    { 'Street Address' => '1 Local St', 'Address Region' => 'QC', 'Address Country' => 'CA', 'Latitude' => '45.5', 'Longitude' => '-73.5' }.each do |label, cache|
      complete.statements.create!(source: @fields.fetch(label), cache: cache, status: 'ok', selected_individual: true)
    end
    first = health_event(1)
    first.statements.find_by!(source: @sources.fetch(@location_property)).update_columns(cache: ['Venues', 'Place', ['A', a.rdf_uri], ['B', b.rdf_uri]].to_json)
    reference(health_event(2), b.rdf_uri)
    reference(health_event(3), complete.rdf_uri)
    past = health_event(4)
    reference(past, historical.rdf_uri)
    past.statements.find_by!(source: @sources.fetch(@date_property)).update_columns(cache: '["2020-01-01"]')
    report = Health::PlaceQuality.call(websites: [@site])
    assert_equal 3, report[:incomplete_identities]
    assert_equal 2, report[:incomplete_with_current_references]
    assert_equal 2, report[:affected_current_events], 'One Event referring to two incomplete Places must be counted once'
    assert_equal 1, report[:incomplete_without_known_current_references]
    assert_equal 2, report[:name_only_with_current_references]
    assert_equal 2, report[:name_only_affected_current_events]
    assert_equal 3, report[:distinct_current_events_referencing_local_places]
    assert_equal 'http://kg.footlight.io/resource/b', report[:places].first[:identity]
    assert_equal 'http://kg.footlight.io/resource/historical', report[:places].last[:identity]
  end

  test 'missing name breaks reference ties and complete local metadata clears maintenance findings' do
    complete = place('footlight:complete', city: 'Montréal')
    { 'Street Address' => '1 Local St', 'Address Region' => 'QC', 'Address Country' => 'CA', 'Latitude' => '45.5', 'Longitude' => '-73.5' }.each do |label, cache|
      complete.statements.create!(source: @fields.fetch(label), cache: cache, status: 'ok', selected_individual: true)
    end
    place('footlight:no-name', name: nil)
    report = Health::PlaceQuality.call(websites: [@site])
    assert_includes report[:places].first[:findings], 'missing_name'
    assert_empty report[:places].last[:findings]
    assert_equal 'maintenance_not_incidents', report[:purpose]
  end
end
