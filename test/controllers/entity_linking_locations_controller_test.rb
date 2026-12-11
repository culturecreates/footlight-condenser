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
    EntityLinking::LocationRefresh.expects(:call).with do |**options|
      options[:website] == @site && options[:statement_ids] == [row.id.to_s] && options[:versions] == { row.id.to_s => 'version' }
    end.returns([{ statement_id: row.id, status: 'held_ambiguous_or_unknown' }])
    post refresh_website_entity_locations_path(@site), params: { request_key: SecureRandom.uuid, statement_ids: [row.id], versions: { row.id => 'version' } }
    assert_response :success
    assert_select '[aria-label="Location refresh outcomes"]', text: /Held ambiguous or unknown/
    assert_select '#entity-backlog'
  end
end
