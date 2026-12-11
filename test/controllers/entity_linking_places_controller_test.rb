require 'test_helper'

class EntityLinkingPlacesControllerTest < ActionDispatch::IntegrationTest
  include HealthFixtures
  self.fixture_table_names = []
  setup do
    build_health_site
    property = Property.create!(rdfs_class: RdfsClass.find_or_create_by!(name: 'Place'), label: 'Name', uri: 'http://schema.org/name')
  end

  test 'creation requires actual search proof review independent metadata and explicit incomplete approval' do
    post website_linked_places_path(@site), params: { fields: { 'Name' => 'Independent venue' } }
    assert_response :conflict
    get new_website_linked_place_path(@site, query: 'Independent venue')
    assert_response :success
    assert_select 'h2', text: 'Existing candidates'
    document = Nokogiri::HTML(response.body)
    proof = document.at_css('input[name=search_proof]')['value']
    key = document.at_css('input[name=request_key]')['value']
    inputs = { fields: { 'Name' => 'Independent venue' }, search_proof: proof, request_key: key,
      reviewed_existing: '1', independent_verified: '1', metadata_source: 'https://publisher.example/venue', allow_incomplete: '1' }
    assert_difference 'Webpage.count', 1 do
      post website_linked_places_path(@site), params: inputs
      assert_response :see_other
    end
    assert_no_difference 'Webpage.count' do
      post website_linked_places_path(@site), params: inputs
      assert_response :see_other
      post website_linked_places_path(@site), params: inputs.deep_merge(fields: { 'Name' => 'Changed after search' })
      assert_response :conflict
    end
    assert_equal 'Native entity review', @site.webpages.sole.statements.sole.status_origin
  end
end
