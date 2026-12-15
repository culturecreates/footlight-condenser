require "test_helper"

class WebsiteWorkspaceTest < ActionDispatch::IntegrationTest
  setup do
    @site = websites(:one)
  end

  test "routine operations are immediately accessible and details remain available" do
    get website_path(@site)
    assert_response :success
    assert_select "#website-operational-workspace" do
      assert_select "form[action=?]", refresh_only_batch_jobs_path(seedurl: @site.seedurl)
      assert_select "a[href=?]", website_guided_review_path(@site)
      assert_select "a[href=?]", sources_path(seedurl: @site.seedurl)
      assert_select "a[href=?]", relationships_website_path(@site)
      assert_select "a[href=?]", statements_path(seedurl: @site.seedurl, status: "problem", selected_individual: true)
    end
    assert_select "details#website-health-evidence:not([open])", count: 1
    assert_select "details.website-danger-zone:not([open])", count: 1
  end

  test "relationship map is read only with bounded branches and scoped recentering" do
    before = Website.order(:id).map(&:attributes)
    get relationships_website_path(@site)
    assert_response :success
    assert_select ".website-map-center", count: 1
    assert_select ".website-map-branch:not([open])", count: 4
    assert_select "main.website-relationship-map form", count: 0
    source = @site.sources.first!
    get relationships_website_path(@site, focus: "source", focus_id: source.id)
    assert_response :success
    assert_select ".website-map-center h2", text: source.property.label
    assert_equal before, Website.order(:id).map(&:attributes)
  end

  test "recenter does not expose a foreign Website Source" do
    foreign = Source.where.not(website_id: @site.id).first!
    get relationships_website_path(@site, focus: "source", focus_id: foreign.id)
    assert_response :not_found
  end
end
