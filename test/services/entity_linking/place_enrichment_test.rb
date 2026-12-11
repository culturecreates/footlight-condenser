require 'test_helper'

class EntityLinking::PlaceEnrichmentTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup do
    build_health_site
    EntityLinking::PlaceWriter::FIELDS.each do |label, (klass, predicate)|
      Property.find_or_create_by!(rdfs_class: RdfsClass.find_or_create_by!(name: klass), label: label, uri: "http://schema.org/#{predicate}")
    end
    @created = EntityLinking::PlaceWriter.create(website: @site, request_key: SecureRandom.uuid, fields: { 'Name' => 'Reviewed independent venue' },
      metadata_source: 'https://publisher.example/venue', independent_verified: true, allow_incomplete: true)
    @page = @site.webpages.sole
    @missing = { 'Street Address' => '1 Publisher Street', 'Address Locality' => 'Montréal', 'Address Region' => 'QC',
      'Address Country' => 'CA', 'Latitude' => '45.5', 'Longitude' => '-73.5' }
  end

  def enrich(**options)
    EntityLinking::PlaceWriter.enrich(**{ website: @site, resource_uri: @page.rdf_uri, request_key: SecureRandom.uuid,
      expected_version: EntityLinking::PlaceWriter.metadata_version(@page.rdf_uri), fields: @missing,
      metadata_source: 'https://publisher.example/venue', independent_verified: true }.merge(options))
  end

  test 'enrichment preserves reviewed name identity Event references and repeat export while clearing maintenance findings' do
    event = health_event(1)
    event.statements.find_by!(source: @sources.fetch(@location_property)).update_columns(cache: ['Venue', 'Place', ['Venue', @page.rdf_uri]].to_json)
    before = event.statements.order(:id).pluck(:id, :cache, :manual, :status, :cache_refreshed)
    name = @page.statements.sole.attributes
    key, version = SecureRandom.uuid, EntityLinking::PlaceWriter.metadata_version(@page.rdf_uri)
    operation = enrich(request_key: key, expected_version: version)
    assert_equal operation.id, enrich(request_key: key, expected_version: version).id
    assert_equal name, Statement.find(name['id']).attributes
    assert_equal @created.resource_uri, @page.reload.rdf_uri
    assert_equal before, event.statements.order(:id).pluck(:id, :cache, :manual, :status, :cache_refreshed)
    assert_empty Health::PlaceQuality.call(websites: [@site])[:places].sole[:findings]
    first = JsonldGenerator.dump_resources_besides_events([@page.rdf_uri])
    assert_equal JSON.parse(first), JSON.parse(JsonldGenerator.dump_resources_besides_events([@page.rdf_uri]))
    assert first.include?('addressLocality')
    assert_equal 1, @site.webpages.where(rdfs_class: RdfsClass.find_by!(name: 'Place')).count
  end

  test 'reviewed conflicts stale edits and unverified provider metadata cannot partially write' do
    before = @page.statements.order(:id).pluck(:id, :cache)
    assert_raises(EntityLinking::PlaceWriter::Conflict) { enrich(fields: @missing.merge('Name' => 'Overwrite')) }
    assert_equal before, @page.statements.order(:id).pluck(:id, :cache)
    assert_raises(EntityLinking::PlaceWriter::Conflict) { enrich(expected_version: 'stale') }
    assert_raises(ArgumentError) { enrich(metadata_source: 'https://maps.google.com/provider') }
    assert_raises(ArgumentError) { enrich(independent_verified: false) }
    assert_equal before, @page.statements.order(:id).pluck(:id, :cache)
  end
end
