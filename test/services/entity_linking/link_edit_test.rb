require 'test_helper'

class EntityLinking::LinkEditTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup do
    build_health_site
    @page = health_event(1)
    @row = @page.statements.find_by!(source: @sources.fetch(@location_property))
    @row.update_columns(cache: ['Venue', 'Place'].to_json, status: 'missing')
    @place = @site.webpages.create!(url: 'footlight:known-place', rdf_uri: 'footlight:known-place', language: 'fr', rdfs_class: RdfsClass.find_or_create_by!(name: 'Place'))
  end

  def edit(**options)
    EntityLinking::LinkEdit.call(**{ website: @site.reload, statement_id: @row.id, request_key: SecureRandom.uuid,
      expected_version: EntityLinking::LinkEdit.version(@row.reload), action: 'add_link', entity_class: 'Place',
      uri: @place.rdf_uri, label: 'Known venue' }.merge(options))
  end

  test 'explicit linking is reviewed idempotent and exactly reversible without changing identity or unrelated Statements' do
    protected = @page.statements.where.not(id: @row.id).order(:id).pluck(:id, :cache, :status, :manual)
    @row.update_columns(cache_changed: Time.iso8601('2026-12-01T12:00:00.123456Z'), cache_refreshed: Time.iso8601('2026-12-01T12:00:00.654321Z'))
    original_times = @row.reload.attributes.slice('cache_changed', 'cache_refreshed')
    original = @row.attributes.slice(*EntityLinking::LinkEdit::STATE).as_json
    request_key, version = SecureRandom.uuid, EntityLinking::LinkEdit.version(@row)
    operation = edit(request_key: request_key, expected_version: version)
    assert_equal operation.id, edit(request_key: request_key, expected_version: version).id
    assert_equal ['http://kg.footlight.io/resource/known-place'], JsonUriWrapper.extract_uris_from_cache(@row.reload.cache)
    assert @row.manual?
    assert_equal 'ok', @row.status
    assert_equal 'Native entity review', @row.status_origin
    assert_equal @page.rdf_uri, @page.reload.rdf_uri
    edit(action: 'undo_link', undo_operation_id: operation.id, edit_reviewed: true, entity_class: nil, uri: nil, label: nil)
    assert_equal original, @row.reload.attributes.slice(*EntityLinking::LinkEdit::STATE).as_json
    assert_equal original_times, @row.attributes.slice('cache_changed', 'cache_refreshed'), 'Undo must preserve full database timestamp precision'
    assert_equal protected, @page.statements.where.not(id: @row.id).order(:id).pluck(:id, :cache, :status, :manual)
  end

  test 'stale submissions wrong classes pending ownership and reviewed edits fail without writes' do
    version = EntityLinking::LinkEdit.version(@row)
    @row.update_columns(cache: ['Changed venue', 'Place'].to_json)
    assert_no_difference 'EntityReviewOperation.count' do
      assert_raises(EntityLinking::LinkEdit::Conflict) { edit(expected_version: version) }
      assert_raises(ArgumentError) { edit(entity_class: 'Person') }
      @row.update_columns(manual: true)
      assert_raises(EntityLinking::LinkEdit::Conflict) { edit }
      @page.update!(resource_list_identity_pending: true)
      assert_raises(EntityLinking::LinkEdit::Conflict) { edit(edit_reviewed: true) }
    end
  end

  test 'unlink suppresses an automatic link and retains unrelated links; changed evidence prevents unsafe undo' do
    other = 'http://kg.artsdata.ca/resource/K1-2'
    @row.update_columns(cache: ['Venues', 'Place', ['Known', @place.rdf_uri], ['Other', other]].to_json)
    operation = edit(action: 'remove_link')
    assert_equal [other], JsonUriWrapper.extract_uris_from_cache(@row.reload.cache)
    assert_includes @row.cache, 'Manually deleted'
    @row.update_columns(status_origin: 'A subsequent reviewed change')
    assert_raises(EntityLinking::LinkEdit::Conflict) do
      edit(action: 'undo_link', undo_operation_id: operation.id, edit_reviewed: true, entity_class: nil, uri: nil, label: nil)
    end
    assert_equal [other], JsonUriWrapper.extract_uris_from_cache(@row.reload.cache)
  end

  test 'multiple performers preserve unrelated additions and unlinking a manual addition does not remove others' do
    klass = RdfsClass.find_or_create_by!(name: 'Person')
    person = @site.webpages.create!(url: 'footlight:person', rdf_uri: 'footlight:person', language: 'fr', rdfs_class: klass)
    property = Property.create!(rdfs_class: @event_class, label: 'Performed by', uri: 'http://schema.org/performer', value_datatype: 'xsd:anyURI')
    source = @site.sources.create!(property: property, selected: true, language: '', algorithm_value: 'manual=')
    @row = @page.statements.create!(source: source, cache: ['Suggestion', 'Organization', ['Other', 'http://www.wikidata.org/entity/Q1']].to_json,
      selected_individual: true, manual: false, status: 'initial')
    assert @row.manual?, 'Existing performer callback protects the Statement'
    edit(entity_class: 'Person', uri: person.rdf_uri, label: 'Person', edit_reviewed: true)
    edit(action: 'remove_link', entity_class: 'Person', uri: person.rdf_uri, label: 'Person', edit_reviewed: true)
    assert_equal ['http://www.wikidata.org/entity/Q1'], JsonUriWrapper.extract_uris_from_cache(@row.reload.cache)
  end

  test 'one to two to one language lifecycle preserves manual ownership and original RDF reference after undo' do
    operation = edit
    en = health_event(2, rdf_uri: @page.rdf_uri, language: 'en')
    en_location = en.statements.find_by!(source: @sources.fetch(@location_property))
    en_location.update_columns(cache: ['Venue', 'Place'].to_json)
    @site.update!(default_language: 'en')
    EntityLinking::LinkEdit.eligible!(@row.reload, @site.reload)
    assert_raises(EntityLinking::LinkEdit::Conflict) { EntityLinking::LinkEdit.eligible!(en_location, @site) }
    @site.update!(default_language: 'fr')
    en.destroy!
    edit(action: 'undo_link', undo_operation_id: operation.id, edit_reviewed: true, entity_class: nil, uri: nil, label: nil)
    assert_equal ['Venue', 'Place'].to_json, @row.reload.cache
    refute @row.manual?
    assert_equal @page.rdf_uri, @page.reload.rdf_uri
  end

  test 'divergent shared language evidence and wrong Website cannot silently select an owner' do
    en = health_event(2, rdf_uri: @page.rdf_uri, language: 'en')
    en.statements.find_by!(source: @sources.fetch(@location_property)).update_columns(cache: ['Divergent', 'Place'].to_json)
    assert_raises(EntityLinking::LinkEdit::Conflict) { edit }
    other = Website.create!(name: 'Other', seedurl: 'other-site', default_language: 'fr')
    assert_raises(EntityLinking::LinkEdit::Conflict) { edit(website: other) }
  end
  test 'undo cannot cross a later RDF identity or Source reassignment even when cache values match' do
    operation = edit
    cache = @row.reload.cache
    original_uri = @page.rdf_uri
    @page.update_columns(rdf_uri: 'footlight:reassigned-event')
    assert_raises(EntityLinking::LinkEdit::Conflict) do
      edit(action: 'undo_link', undo_operation_id: operation.id, edit_reviewed: true, entity_class: nil, uri: nil, label: nil)
    end
    assert_equal cache, @row.reload.cache
    @page.update_columns(rdf_uri: original_uri)
    source = @site.sources.create!(property: @location_property, language: '', selected: true, algorithm_value: 'manual=Changed')
    @row.update_columns(source_id: source.id)
    assert_raises(EntityLinking::LinkEdit::Conflict) do
      edit(action: 'undo_link', undo_operation_id: operation.id, edit_reviewed: true, entity_class: nil, uri: nil, label: nil)
    end
    assert_equal cache, @row.reload.cache
  end

end
