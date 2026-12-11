require 'test_helper'

class EntityLinking::PlaceWriterConcurrencyTest < ActiveSupport::TestCase
  self.fixture_table_names = []
  self.use_transactional_tests = false

  setup do
    @created_properties = []
    EntityLinking::PlaceWriter::FIELDS.each do |label, (klass, predicate)|
      type = RdfsClass.find_or_create_by!(name: klass)
      next if Property.exists?(rdfs_class: type, label: label, uri: "http://schema.org/#{predicate}")
      @created_properties << Property.create!(rdfs_class: type, label: label, uri: "http://schema.org/#{predicate}").id
    end
    @sites = 2.times.map { Website.create!(name: 'Concurrent Place QA', seedurl: "place-qa-#{SecureRandom.hex(8)}", default_language: 'fr') }
    @keys = 2.times.map { SecureRandom.uuid }
    @identifier = "synthetic-#{SecureRandom.hex(12)}"
  end

  teardown do
    # Delete only this nontransactional test's own disposable fixture records.
    EntityReviewOperation.where(website_id: @sites.map(&:id)).delete_all
    EntityExternalIdentifier.where(provider: 'google_places', value: @identifier).delete_all
    @sites.each(&:destroy!)
    Property.where(id: @created_properties).delete_all
  end

  def parallel_create(sites, keys)
    ready, start = Queue.new, Queue.new
    threads = sites.zip(keys).map do |site, key|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          start.pop
          EntityLinking::PlaceWriter.create(website: Website.find(site.id), request_key: key,
            fields: { 'Name' => 'Independent concurrent venue' }, metadata_source: 'https://publisher.example/venue',
            independent_verified: true, allow_incomplete: true, google_place_id: @identifier).resource_uri
        end
      end
    end
    2.times { ready.pop }
    2.times { start << true }
    threads.map(&:value)
  end

  test 'cross-Website concurrent stable identifier claims produce one Place identity' do
    uris = parallel_create(@sites, @keys)
    assert_equal 1, uris.uniq.size
    assert_equal 1, Webpage.where(website_id: @sites.map(&:id)).count
    assert_equal 1, EntityExternalIdentifier.where(value: @identifier).count
    assert_equal 2, EntityReviewOperation.where(request_key: @keys).count
  end


  test 'concurrent stale link decisions cannot overwrite the winner' do
    venue = EntityLinking::PlaceWriter.create(website: @sites.first, request_key: SecureRandom.uuid, fields: { 'Name' => 'Concurrent venue' },
      metadata_source: 'https://publisher.example/venue', independent_verified: true, allow_incomplete: true)
    event_class = RdfsClass.find_or_create_by!(name: 'Event')
    property = Property.create!(rdfs_class: event_class, label: 'Location', uri: 'http://schema.org/location', value_datatype: 'xsd:anyURI')
    @created_properties << property.id
    source = @sites.first.sources.create!(property: property, language: '', selected: true, algorithm_value: 'manual=Venue')
    page = @sites.first.webpages.create!(url: 'https://publisher.example/event', rdf_uri: "footlight:#{SecureRandom.uuid}", language: 'fr', rdfs_class: event_class)
    row = page.statements.create!(source: source, cache: ['Venue', 'Place'].to_json, status: 'missing', selected_individual: true)
    version = EntityLinking::LinkEdit.version(row)
    ready, start = Queue.new, Queue.new
    threads = @keys.map do |key|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true; start.pop
          begin
            operation = EntityLinking::LinkEdit.call(website: Website.find(@sites.first.id), statement_id: row.id, request_key: key,
              expected_version: version, action: 'add_link', entity_class: 'Place', uri: venue.resource_uri, label: 'Venue')
            [:saved, operation.id]
          rescue EntityLinking::LinkEdit::Conflict
            [:conflict]
          end
        end
      end
    end
    2.times { ready.pop }; 2.times { start << true }
    outcomes = threads.map(&:value)
    assert_equal [:conflict, :saved], outcomes.map(&:first).sort
    assert_equal 1, EntityReviewOperation.where(website_id: @sites.first.id, kind: 'add_link').count
    assert_equal [Webpages::PublisherUrl.canonical_identity(venue.resource_uri)], JsonUriWrapper.extract_uris_from_cache(row.reload.cache)
  end

  test 'same-request concurrent retries preserve one receipt and one Place' do
    uris = parallel_create([@sites.first, @sites.first], [@keys.first, @keys.first])
    assert_equal 1, uris.uniq.size
    assert_equal 1, Webpage.where(website_id: @sites.map(&:id)).count
    assert_equal 1, EntityReviewOperation.where(request_key: @keys).count
  end
end
