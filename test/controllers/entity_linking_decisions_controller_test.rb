require 'test_helper'

class EntityLinkingDecisionsControllerTest < ActionDispatch::IntegrationTest
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  test 'operator links through an explicit Statement scope and can inspect the undo action' do
    page = health_event(1)
    row = page.statements.find_by!(source: @sources.fetch(@location_property))
    row.update_columns(cache: ['Venue', 'Place'].to_json)
    get website_entity_decision_path(@site, row)
    assert_response :success
    assert_select 'a', text: 'Search candidates for this Statement'
    get search_website_entity_linking_path(@site, property: 'Location', query: 'Venue', statement_id: row.id)
    assert_response :success
    assert_select 'input[name=statement_id]'
    post website_entity_decision_path(@site, row), params: { expected_version: EntityLinking::LinkEdit.version(row.reload), request_key: SecureRandom.uuid,
      decision: 'add_link', entity_class: 'Place', uri: 'http://kg.artsdata.ca/resource/K1-2', label: 'Reviewed venue' }
    assert_response :see_other
    follow_redirect!
    assert_select 'input[value="Undo this decision"]'
    assert_equal ['http://kg.artsdata.ca/resource/K1-2'], JsonUriWrapper.extract_uris_from_cache(row.reload.cache)
    post website_entity_decision_path(@site, row), params: { expected_version: 'stale', request_key: SecureRandom.uuid, decision: 'remove_link' }
    assert_response :conflict
  end
end
