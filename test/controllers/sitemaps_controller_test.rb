require "test_helper"

class SitemapsControllerTest < ActionDispatch::IntegrationTest
  test "sitemap exposes global destinations and selected Website tools without operational forms" do
    site = websites(:one)
    get sitemap_path(seedurl: site.seedurl)
    assert_response :success
    assert_select "nav[aria-label='Condenser'] a[data-navigation-section='sitemap'][aria-current='true']"
    assert_select ".condenser-sitemap" do
      [health_dashboard_path(tab: "ranks"), health_dashboard_path(tab: "map"), health_ranking_audits_path,
        reports_path, distillator_cache_index_path, distillator_transition_batches_path,
        webpages_path(seedurl: "all"), website_health_map_path(site), website_sources_index_path_for(site),
        website_guided_review_path(site), edit_website_path(site)].each do |path|
        assert_select "a[href=?]", path, minimum: 1
      end
      assert_select "form[method=post]", count: 0
    end
  end

  test "global audit page has a direct Health section and no sticky Website workspace" do
    get sitemap_path(seedurl: websites(:one).seedurl)
    get health_ranking_audits_path
    assert_response :success
    assert_select "nav[aria-label='Condenser'] a[data-navigation-section='health'][aria-current='true']"
    assert_select "nav[data-section-tabs='health'] a[href=?][aria-current=page]", health_ranking_audits_path
    assert_select "nav[aria-label='Current website']", count: 0
  end

  private

  def website_sources_index_path_for(site)
    sources_path(seedurl: site.seedurl, selected: true, term: "xpath", per_page: 100)
  end
end
