require 'test_helper'

class EntityLinking::PlaceWriterTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup do
    build_health_site
    EntityLinking::PlaceWriter::FIELDS.each do |label, (klass, predicate)|
      Property.find_or_create_by!(rdfs_class: RdfsClass.find_or_create_by!(name: klass), label: label, uri: "http://schema.org/#{predicate}")
    end
    @request_key = SecureRandom.uuid
    @fields = { 'Name' => 'Independent central', 'alternateName' => 'Central Montréal', 'Street Address' => '1 Independent Street',
      'Address Locality' => 'Montréal', 'Address Region' => 'QC', 'Address Country' => 'CA', 'Latitude' => '45.5', 'Longitude' => '-73.5' }
  end

  def create(**options)
    EntityLinking::PlaceWriter.create(**{ website: @site, request_key: @request_key, fields: @fields,
      metadata_source: 'https://publisher.example/venue', independent_verified: true }.merge(options))
  end

  test 'creation is reviewed atomic idempotent and immediately locally searchable with stable RDF' do
    before_events = @site.webpages.event_pages.pluck(:id, :rdf_uri)
    result = create(google_place_id: 'synthetic-id')
    assert_equal result.id, create(google_place_id: 'synthetic-id').id
    assert_equal 1, @site.webpages.count
    page = @site.webpages.sole
    assert_equal result.resource_uri, page.rdf_uri
    assert page.statements.all? { |row| row.manual? && row.selected_individual? && row.status == 'ok' }
    assert_equal @fields.size, page.statements.count
    found = EntityLinking::Search.call(provider: 'Footlight', entity_class: 'Place', query: 'Central Montréal', artsdata_url: 'unused')
    assert_equal [page.rdf_uri], found[:candidates].pluck(:uri)
    assert_equal 0, Health::PlaceQuality.call(websites: [@site])[:incomplete_identities]
    assert_equal before_events, @site.webpages.event_pages.pluck(:id, :rdf_uri)
    graph = JSON.parse(JsonldGenerator.dump_resources_besides_events([page.rdf_uri]))
    place = graph.find { |node| node['@id'] == Webpages::PublisherUrl.canonical_identity(page.rdf_uri) }
    assert_equal ['http://schema.org/Place'], place['@type']
    assert_equal 'Independent central', place['http://schema.org/name'].sole['@value']
    assert graph.any? { |node| node['http://schema.org/addressLocality']&.any? { |value| value['@value'] == 'Montréal' } }
    assert_equal 'google_places', EntityExternalIdentifier.sole.provider
    assert_equal 'synthetic-id', EntityExternalIdentifier.sole.value
    refute graph.any? { |node| node.to_json.include?('Google') }
  end

  test 'same stable identifier reuses reviewed identity and never overwrites its metadata' do
    original = create(google_place_id: 'synthetic-id')
    before = Statement.order(:id).pluck(:id, :cache, :manual, :status, :updated_at)
    result = create(request_key: SecureRandom.uuid, fields: @fields.merge('Name' => 'Different supplied name'), google_place_id: 'synthetic-id')
    assert_equal original.resource_uri, result.resource_uri
    assert result.details['reused_identifier']
    assert_equal before, Statement.order(:id).pluck(:id, :cache, :manual, :status, :updated_at)
    assert_raises(EntityLinking::PlaceWriter::Conflict) { create(fields: @fields.merge('Name' => 'Changed retry'), google_place_id: 'synthetic-id') }
    assert_equal 1, @site.webpages.count
  end

  test 'name-only creation requires explicit approval and enters maintenance census' do
    assert_raises(ArgumentError) { create(fields: { 'Name' => 'Only name' }) }
    assert_no_difference 'Webpage.count' do
      assert_raises(ArgumentError) { create(independent_verified: false) }
      assert_raises(ArgumentError) { create(metadata_source: 'https://maps.google.com/place') }
      assert_raises(ArgumentError) { create(fields: @fields.merge('google_content' => 'Provider content')) }
    end
    result = create(fields: { 'Name' => 'Only name' }, allow_incomplete: true)
    row = Health::PlaceQuality.call(websites: [@site])[:places].sole
    assert_equal Webpages::PublisherUrl.canonical_identity(result.resource_uri), row[:identity]
    assert_includes row[:findings], 'name_only'
    assert result.details['incomplete']
  end

  test 'failed required field configuration rolls back receipt identifier resource source and Statements' do
    Property.where(label: 'Longitude', rdfs_class: RdfsClass.find_by!(name: 'Place')).delete_all
    before = [EntityReviewOperation.count, EntityExternalIdentifier.count, Webpage.count, Source.count, Statement.count]
    assert_raises(ActiveRecord::RecordNotFound) { create(google_place_id: 'synthetic-id') }
    assert_equal before, [EntityReviewOperation.count, EntityExternalIdentifier.count, Webpage.count, Source.count, Statement.count]
    assert_raises(ArgumentError) { create(fields: @fields.merge('Latitude' => '1000')) }
  end

  test 'legacy Console Google identity is reused and conflicting identity claims are held' do
    result = create
    page = @site.webpages.sole
    property = Property.create!(rdfs_class: page.rdfs_class, label: 'Same As', uri: 'http://schema.org/sameAs', value_datatype: 'xsd:anyURI')
    source = @site.sources.create!(property: property, language: '', selected: true, algorithm_value: 'manual=')
    cache = ['Google Place legacy-id', 'Place', ['Google Place legacy-id', 'https://maps.google.com/?cid=123']].to_json
    page.statements.create!(source: source, cache: cache, manual: true, selected_individual: true, status: 'ok')
    reused = create(request_key: SecureRandom.uuid, google_place_id: 'legacy-id')
    assert_equal Webpages::PublisherUrl.canonical_identity(result.resource_uri), reused.resource_uri
    assert_equal 1, @site.webpages.count
    # A distinct identifier claimed by two existing identities must not choose either.
    copy = @site.webpages.create!(url: 'footlight:other', rdf_uri: 'footlight:other', language: 'fr', rdfs_class: page.rdfs_class)
    [page, copy].each do |member|
      member.statements.find_or_initialize_by(source: source).tap do |row|
        row.assign_attributes(cache: cache.gsub('legacy-id', 'conflict-id'), manual: true, selected_individual: true, status: 'ok')
        row.save!
      end
    end
    assert_raises(EntityLinking::PlaceWriter::Conflict) { create(request_key: SecureRandom.uuid, google_place_id: 'conflict-id') }
    refute EntityExternalIdentifier.exists?(value: 'conflict-id')
  end
end
