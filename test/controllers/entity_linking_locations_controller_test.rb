require 'test_helper'

class EntityLinkingLocationsControllerTest < ActionDispatch::IntegrationTest
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  test 'bulk operation is explicit bounded and renders individual outcomes in the existing workspace' do
    post refresh_website_entity_locations_path(@site)
    assert_response :unprocessable_entity
    page = health_event(1)
    row = page.statements.find_by!(source: @sources.fetch(@location_property))
    # Held/failed rows remain in the review groups after a POST from the
    # namespaced LocationsController, whose partial lookup differs from GET.
    row.update_columns(cache: ['Unresolved venue after refresh', 'Place'].to_json, status: 'missing')
    EntityLinking::LocationRefresh.expects(:call).with do |**options|
      options[:website] == @site && options[:statement_ids] == [row.id.to_s] && options[:versions] == { row.id.to_s => 'version' }
    end.returns([{ statement_id: row.id, status: 'held_ambiguous_or_unknown' }])
    post refresh_website_entity_locations_path(@site), params: { request_key: SecureRandom.uuid, statement_ids: [row.id], versions: { row.id => 'version' } }
    assert_response :success
    assert_select '[aria-label="Location refresh outcomes"]', text: /Held ambiguous or unknown/
    assert_select '#entity-backlog'
    assert_select '#entity-backlog', text: /Unresolved venue after refresh/
  end

  test 'group selection narrows explicit refresh choices while retaining the complete review inventory' do
    first, second = health_event(1), health_event(2)
    a = first.statements.find_by!(source: @sources.fetch(@location_property))
    b = second.statements.find_by!(source: @sources.fetch(@location_property))
    a.update_columns(cache: ['First independent venue', 'Place'].to_json, status: 'missing')
    b.update_columns(cache: ['Second independent venue', 'Place'].to_json, status: 'missing')
    get website_entity_linking_path(@site), params: { location_name: 'Second independent venue' }
    assert_response :success
    assert_select "input[name='statement_ids[]'][value='#{b.id}']"
    assert_select "input[name='statement_ids[]'][value='#{a.id}']", count: 0
    assert_select '#entity-backlog', text: /First independent venue/
    assert_select '#entity-backlog', text: /Second independent venue/
    assert_select "input[name='location_name'][value='Second independent venue']"
    EntityLinking::LocationRefresh.expects(:call).never
    get website_entity_linking_path(@site), params: { location_name: 'Unknown group' }
    assert_select "input[name='statement_ids[]']", count: 0
  end
end
