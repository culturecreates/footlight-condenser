require 'test_helper'

class EntityLinking::LocationRefreshTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup do
    build_health_site
    @location_property.update!(value_datatype: 'xsd:anyURI', expected_class: 'Place')
    @sources.fetch(@location_property).update!(algorithm_value: 'manual=Chasse-Galerie independent')
    EntityLinking::PlaceWriter::FIELDS.each do |label, (klass, predicate)|
      Property.find_or_create_by!(rdfs_class: RdfsClass.find_or_create_by!(name: klass), label: label, uri: "http://schema.org/#{predicate}")
    end
    @place = EntityLinking::PlaceWriter.create(website: @site, request_key: SecureRandom.uuid,
      fields: { 'Name' => 'Independent venue', 'alternateName' => 'Chasse-Galerie independent' },
      metadata_source: 'https://publisher.example/venue', independent_verified: true, allow_incomplete: true)
  end

  def unresolved(n)
    page = health_event(n)
    row = page.statements.find_by!(source: @sources.fetch(@location_property))
    row.update_columns(cache: ['Chasse-Galerie independent', 'Place'].to_json, status: 'missing', manual: false)
    row
  end

  def refresh(rows, **options)
    EntityLinking::LocationRefresh.call(**{ website: @site, statement_ids: rows.map(&:id),
      versions: rows.to_h { |row| [row.id.to_s, EntityLinking::LinkEdit.version(row.reload)] }, request_key: SecureRandom.uuid }.merge(options))
  end

  test 'create once then refresh real DSL for several Events; protect reviewed and retain unrelated publication failures' do
    rows = 3.times.map { |n| unresolved(n + 1) }
    protected = unresolved(4)
    protected.update_columns(manual: true)
    protected_before = protected.reload.attributes
    rows.last.webpage.statements.find_by!(source: @sources.fetch(@title_property)).update_columns(cache: '', status: 'missing')
    HTTParty.expects(:get).never
    key = SecureRandom.uuid
    versions = (rows + [protected]).to_h { |row| [row.id.to_s, EntityLinking::LinkEdit.version(row.reload)] }
    result = refresh(rows + [protected], request_key: key, versions: versions)
    assert_equal %w[refreshed refreshed refreshed protected], result.pluck(:status)
    assert_equal result, refresh(rows + [protected], request_key: key, versions: versions)
    rows.each { |row| assert_equal [@place.resource_uri], JsonUriWrapper.extract_uris_from_cache(row.reload.cache) }
    assert_equal protected_before, protected.reload.attributes
    assert_equal 1, @site.webpages.where(rdfs_class: RdfsClass.find_by!(name: 'Place')).count
    assert Webpage.publishable.where(id: rows.first.webpage_id).exists?
    refute Webpage.publishable.where(id: rows.last.webpage_id).exists?, 'Unrelated missing Title remains unpublishable'
    graph = JSON.parse(JsonldGenerator.dump_events([rows.first.webpage.rdf_uri]))
    root = graph.find { |node| node['@id'] == Webpages::PublisherUrl.canonical_identity(rows.first.webpage.rdf_uri) }
    assert_equal Webpages::PublisherUrl.canonical_identity(@place.resource_uri), root['http://schema.org/location'].sole['@id']
  end

  test 'ambiguous homonyms are held without choosing a winner and an independent failure does not stop other Events' do
    ambiguous = unresolved(1)
    EntityLinking::PlaceWriter.create(website: @site, request_key: SecureRandom.uuid, fields: { 'Name' => 'Other same alias', 'alternateName' => 'Chasse-Galerie independent' },
      metadata_source: 'https://publisher.example/other', independent_verified: true, allow_incomplete: true)
    before = ambiguous.reload.attributes
    assert_equal 'held_ambiguous_or_unknown', refresh([ambiguous]).sole[:status]
    assert_equal before, ambiguous.reload.attributes
    # Make aliases distinct through an explicitly independent second venue.
    @sources.fetch(@location_property).update!(algorithm_value: 'manual=Independent venue')
    valid = unresolved(2)
    valid.update_columns(cache: ['Independent venue', 'Place'].to_json)
    broken = unresolved(3)
    bad_source = @site.sources.create!(property: @location_property, selected: true, language: '', algorithm_value: 'ruby=raise "controlled extraction error"')
    broken.update_columns(source_id: bad_source.id, cache: ['Independent venue', 'Place'].to_json)
    result = refresh([broken, valid])
    assert_equal %w[failed refreshed], result.pluck(:status)
    assert_equal [@place.resource_uri], JsonUriWrapper.extract_uris_from_cache(valid.reload.cache)
    assert_equal ['Independent venue', 'Place'].to_json, broken.reload.cache
  end
  test 'deferred work and fresh extraction ambiguity retain old values without blocking independent refreshes' do
    first, second = unresolved(1), unresolved(2)
    helper = Object.new
    deferred_id = first.id
    helper.define_singleton_method(:refresh_statement_helper) do |row|
      raise Distillator::Pacing::Deferred.new(reason: 'fixture_cooldown', retry_at: 1.minute.from_now) if row.id == deferred_id
      ApplicationController.helpers.refresh_statement_helper(row)
    end
    result = refresh([first, second], helper: helper)
    assert_equal %w[deferred refreshed], result.pluck(:status)
    assert_equal ['Chasse-Galerie independent', 'Place'].to_json, first.reload.cache
    assert result.first[:retry_at]
    long_name = unresolved(3)
    long_name.update_columns(cache: ['X' * 201, 'Place'].to_json)
    assert_equal %w[held_ambiguous_or_unknown refreshed], refresh([long_name, second]).pluck(:status)
    # The saved name is unambiguous, but the fresh DSL now discovers a homonym.
    2.times do |n|
      EntityLinking::PlaceWriter.create(website: @site, request_key: SecureRandom.uuid, fields: { 'Name' => "Fresh venue #{n}", 'alternateName' => 'Fresh ambiguous alias' },
        metadata_source: 'https://publisher.example/venue', independent_verified: true, allow_incomplete: true)
    end
    @sources.fetch(@location_property).update!(algorithm_value: 'manual=Fresh ambiguous alias')
    before = first.reload.attributes.slice(*EntityLinking::LinkEdit::STATE)
    assert_equal 'held_ambiguous', refresh([first]).sole[:status]
    assert_equal before, first.reload.attributes.slice(*EntityLinking::LinkEdit::STATE)
  end

end
