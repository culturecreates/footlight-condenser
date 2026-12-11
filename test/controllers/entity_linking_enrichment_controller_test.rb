require 'test_helper'

class EntityLinkingEnrichmentControllerTest < ActionDispatch::IntegrationTest
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  test 'enrichment form preserves URI and requires independently verified missing metadata' do
    klass = RdfsClass.find_or_create_by!(name: 'Place')
    Property.create!(rdfs_class: klass, label: 'Latitude', uri: 'http://schema.org/latitude')
    page = @site.webpages.create!(url: 'footlight:existing-place', rdf_uri: 'footlight:existing-place', language: 'fr', rdfs_class: klass)
    get edit_website_linked_place_path(@site, page)
    assert_response :success
    assert_select 'input[name=metadata_version]'
    patch website_linked_place_path(@site, page), params: { request_key: SecureRandom.uuid, metadata_version: EntityLinking::PlaceWriter.metadata_version(page.rdf_uri),
      fields: { 'Latitude' => '45.5' }, metadata_source: 'https://publisher.example/venue', independent_verified: '1' }
    assert_response :see_other
    assert_equal 'footlight:existing-place', page.reload.rdf_uri
    assert_equal '45.5', page.statements.sole.cache
  end
end
