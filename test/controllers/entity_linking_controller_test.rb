require "test_helper"

class EntityLinkingControllerTest < ActionDispatch::IntegrationTest
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  test "opens a read-only backlog from Website Health and exposes evidence as JSON" do
    @site.update!(city: "Lavaltrie", province: "QC")
    page = health_event(1)
    statement = page.statements.find_by!(source: @sources.fetch(@location_property))
    statement.update_columns(cache: ["Église Saint-Antoine", "Place"].to_json, status: "missing")
    before = Statement.order(:id).pluck(:id, :cache, :status, :updated_at)
    get website_health_path(@site)
    assert_response :success
    assert_select "a[href='#{website_entity_linking_path(@site)}']", text: "Entity linking"
    get website_entity_linking_path(@site)
    assert_response :success
    assert_select "#entity-backlog", text: /Lavaltrie, QC/
    assert_select "tr[data-entity-backlog-kind='unlinked']", text: /Église Saint-Antoine/
    assert_select "a[href='#{statement_path(statement)}']"
    get website_entity_linking_path(@site, format: :json)
    assert_response :success
    assert_equal 1, JSON.parse(response.body).fetch("affected_events")
    assert_equal before, Statement.order(:id).pluck(:id, :cache, :status, :updated_at)
  end
end
