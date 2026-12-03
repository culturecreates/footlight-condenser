require "test_helper"

class ConsolidatedProductionWebsiteTest < ActionDispatch::IntegrationTest
  test "production geography and prevalidation defaults coexist with staging graph validation" do
    site = Website.new(name: "Production settings", seedurl: "consolidated-settings",
      graph_name: "https://example.test/graph", province: " qc ", city: " Montréal ")
    assert site.valid?, site.errors.full_messages.join(", ")
    assert_equal ["en", "QC", "Montréal"], [site.default_language, site.province, site.city]
    site.graph_name = "ftp://example.test/graph"
    assert_not site.valid?
    assert site.errors[:graph_name].any?
    site.province = "not-a-province"
    site.valid?
    assert_nil site.province
  end

  test "geography remains editable and visible alongside health and workflow controls" do
    site = websites(:one)
    patch website_path(site), params: { website: { province: " on ", city: " Ottawa ", fetch_pacing_mode: "observe" } }
    assert_response :redirect
    assert_equal ["ON", "Ottawa", "observe"], site.reload.attributes.values_at("province", "city", "fetch_pacing_mode")
    get website_path(site)
    assert_response :success
    assert_select "#website-health [data-health-dimension]", count: 5
    assert_select "dt", text: "Province"
    assert_select "dd", text: "ON"
    assert_select "dd", text: "Ottawa"
    get edit_website_path(site)
    assert_select "select#website_province option[value=ON][selected]", count: 1
    assert_select "input#website_city[value=Ottawa]", count: 1
    get websites_path
    assert_select "[data-website-id='#{site.id}'] [data-website-geography]", text: "ON · Ottawa"
  end
end
