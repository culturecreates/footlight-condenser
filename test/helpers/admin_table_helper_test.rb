require "test_helper"

class AdminTableHelperTest < ActionView::TestCase
  tests AdminTableHelper

  test "Website metrics start with greatest values" do
    @request.path_parameters = { controller: "websites", action: "index" }
    %w[event_pages_count statements_count publishable_event_percentage refreshed_24h last_refresh].each do |column|
      assert_includes admin_sortable(column, filters: {}), "direction=desc"
    end
    assert_includes admin_sortable("name", filters: {}), "direction=asc"
  end

  test "admin_sortable preserves filters and toggles direction" do
    @request.path_parameters = { controller: "distillator/cache", action: "index" }
    params[:sort] = "name"
    params[:direction] = "asc"

    html = admin_sortable("name", "Name", filters: { term: "needle" })

    assert_includes html, "term=needle"
    assert_includes html, "sort=name"
    assert_includes html, "direction=desc"
    assert_includes html, "Name ↑"
  end
end
