require "test_helper"

class OperatorWebsiteScopeTest < ActionDispatch::IntegrationTest
  setup do
    @active = websites(:one)
    @active.update_columns(operational_status: "active", schedule_every_days: nil, monitorable: false, distillator_mode: "legacy")
    @inactive = websites(:two)
    @inactive.update_columns(operational_status: "inactive", preferred: true)
    @template = create_site("Configuration template", "operator-template")
    @test_site = create_site("Test venue", "operator-test")
    @qa = create_site("Disposable copy", "operator-copy", test_copy_of_website: @active)
  end

  test "operational membership is independent of schedule monitoring and rollout mode" do
    assert_includes OperatorWebsiteScope.relation.ids, @active.id
    excluded = [@inactive, @template, @test_site, @qa].map(&:id)
    assert_empty OperatorWebsiteScope.relation.ids & excluded
    assert_includes OperatorWebsiteScope.relation("inactive").ids, @inactive.id
    assert_includes OperatorWebsiteScope.relation("templates").ids, @template.id
    assert_includes OperatorWebsiteScope.relation("tests").ids, @qa.id
    assert_equal Website.ids.sort, OperatorWebsiteScope.relation("inventory").ids.sort
    assert_equal OperatorWebsiteScope.relation.ids.sort, OperatorWebsiteScope.relation("invalid").ids.sort
  end

  test "dashboard defaults to operational websites but management scopes retain edit access" do
    get websites_path
    assert_response :success
    assert_select "select[name=site_scope] option[selected]", text: "Active websites"
    assert_select "tr[data-website-id='#{@active.id}']", count: 1
    [@inactive, @template, @test_site, @qa].each do |site|
      assert_select "tr[data-website-id='#{site.id}']", count: 0
    end
    { "inactive" => @inactive, "templates" => @template, "tests" => @qa }.each do |scope, site|
      get websites_path, params: { site_scope: scope, dashboard: "information", view: "all" }
      assert_response :success
      assert_select "tr[data-website-id='#{site.id}'] a[href=?]", website_path(site), minimum: 1
      assert_select "tr[data-website-id='#{@active.id}']", count: 0
      assert_select "select[name=site_scope] option[value=?][selected]", scope, count: 1
      get edit_website_path(site)
      assert_response :success
    end
    get websites_path(format: :json)
    assert_response :success
    assert_includes response.parsed_body.pluck("id"), @qa.id
  end

  test "cohort and preferred intersect with scope and stay selected when switching scopes" do
    @active.update_columns(seedurl: "co-motion-ca", name: "Co-motion Laval", preferred: true)
    @inactive.update_columns(name: "Minotaure", distillator_mode: "shadow")
    @test_site.update_columns(name: "Culture 3R", test_copy_of_website_id: @active.id, preferred: true)
    other_client = create_site("Culture La Tuque", "operator-other-client")
    nonclient = create_site("Other preferred venue", "operator-other-preferred", preferred: true)
    options = { cohort: "client_sites", view: "preferred", sort: "name", direction: "desc", dashboard: "information" }
    get websites_path, params: options
    assert_response :success
    assert_select "tr.website-index-row", count: 1
    assert_select "tr[data-website-id='#{@active.id}']", count: 1
    assert_select "tr[data-website-id='#{other_client.id}']", count: 0
    assert_select "tr[data-website-id='#{nonclient.id}']", count: 0
    assert_select "select[name=view] option[value=preferred][selected]", text: "Preferred (1)"
    assert_select "nav[aria-label='Website rollout filters'] a", text: "All modes: 1"
    inactive_path = websites_path(options.merge(site_scope: "inactive"))
    assert_select "form.website-index-filters" do
      assert_select "select[name=site_scope][data-website-filter-auto-submit] option[value=inactive]"
      assert_select "select[name=view] option[value=preferred][selected]"
      assert_select "select[name=cohort] option[value=client_sites][selected]"
      assert_select "input[name=sort][value=name]"
      assert_select "input[name=direction][value=desc]"
    end
    get inactive_path
    assert_response :success
    assert_select "tr.website-index-row", count: 1
    assert_select "tr[data-website-id='#{@inactive.id}']", count: 1
    assert_select "select[name=view] option[value=preferred][selected]", text: "Preferred (1)"
    assert_select "select[name=cohort] option[value=client_sites][selected]", count: 1
    assert_select "nav[aria-label='Website rollout filters'] a", text: "All modes: 1"
    get websites_path, params: options.merge(site_scope: "tests")
    assert_response :success
    assert_select "tr.website-index-row", count: 1
    assert_select "tr[data-website-id='#{@test_site.id}']", count: 1
    get websites_path, params: options.merge(view: "all")
    assert_response :success
    assert_select "tr.website-index-row", count: 2
    assert_select "nav[aria-label='Website rollout filters'] a", text: "All modes: 2"
    assert @inactive.reload.preferred?
    assert @test_site.reload.preferred?
  end

  test "statement global scope uses webpage ownership and retains explicit nonoperational drilldowns and legacy JSON" do
    active = statements(:one)
    excluded = statements(:two)
    [active, excluded].each { |row| row.update_columns(cache: "operator-scope-marker") }
    assert_equal @inactive.id, excluded.webpage.website_id
    assert_equal @active.id, excluded.source.website_id

    get statements_path, params: { seedurl: "all", cache: "operator-scope-marker" }
    assert_response :success
    assert_select ".statements-table a[href=?]", statement_path(active), minimum: 1
    assert_select ".statements-table a[href=?]", statement_path(excluded), count: 0
    [@inactive, @template, @test_site, @qa].each do |site|
      assert_select "select[name=seedurl] option[value=?]", site.seedurl, count: 0
    end

    get statements_path, params: { seedurl: @inactive.seedurl, cache: "operator-scope-marker" }
    assert_response :success
    assert_select ".statements-table a[href=?]", statement_path(excluded), minimum: 1
    assert_select "select[name=seedurl] option[value=?][selected]", @inactive.seedurl, count: 1

    get statements_path(format: :json), params: { seedurl: "all", cache: "operator-scope-marker" }
    assert_response :success
    assert_equal [active.id, excluded.id].sort, response.parsed_body.pluck("id").sort
  end

  test "statement batch refresh respects the same global operational scope" do
    active = statements(:one)
    excluded = statements(:two)
    [active, excluded].each { |row| row.update_columns(cache: "operator-batch-marker") }
    proxy = mock("operational batch refresh")
    proxy.expects(:refresh_statement_helper).with(active).once.returns(data: ["ok"], trace: nil, errors: [])
    proxy.expects(:refresh_statement_helper).with(excluded).never
    StatementsController.any_instance.stubs(:helpers).returns(proxy)
    post batch_update_statements_path, params: { seedurl: "all", cache: "operator-batch-marker", commit: "Refresh all listed" }
    assert_response :redirect
    assert_match(/Statements refreshed/, flash[:notice].to_s)
  end

  test "source and webpage global lists exclude nonoperational websites but retain explicit drilldowns" do
    sources(:one).update_columns(algorithm_value: "manual=operator-scope-marker")
    sources(:two).update_columns(algorithm_value: "manual=operator-scope-marker")
    get sources_path, params: { seedurl: "all", term: "operator-scope-marker" }
    assert_response :success
    assert_select ".sources-table tbody tr", count: 1
    assert_select ".sources-table tbody .sources-secondary-text", text: @active.seedurl
    get sources_path, params: { seedurl: @inactive.seedurl, term: "operator-scope-marker", per_page: 100 }
    assert_response :success
    assert_select ".sources-table tbody .sources-secondary-text", text: @inactive.seedurl

    active = webpages(:one)
    excluded = webpages(:two)
    active.update_columns(url: "https://example.org/operator-scope-marker/active")
    excluded.update_columns(url: "https://example.org/operator-scope-marker/inactive")
    get webpages_path, params: { seedurl: "all", scope: "all", term: "operator-scope-marker" }
    assert_response :success
    assert_select ".webpages-table a[href=?]", active.url, minimum: 1
    assert_select ".webpages-table a[href=?]", excluded.url, count: 0
    get webpages_path, params: { seedurl: @inactive.seedurl, scope: "all", term: "operator-scope-marker" }
    assert_response :success
    assert_select ".webpages-table a[href=?]", excluded.url, minimum: 1
  end

  test "empty operational population never falls back to unrestricted listings" do
    Website.update_all(operational_status: "inactive")
    assert_empty OperatorWebsiteScope.relation
    get statements_path, params: { seedurl: "all" }
    assert_response :success
    assert_select ".statements-table tbody tr a[href*='/statements/']", count: 0
    get sources_path, params: { seedurl: "all" }
    assert_response :success
    assert_select ".sources-table tbody tr .sources-secondary-text", count: 0
    get webpages_path, params: { seedurl: "all", scope: "all" }
    assert_response :success
    assert_select ".webpages-table tbody tr a[href*='/webpages/']", count: 0
  end

  test "monitoring hides nonoperational sites by default and exposes explicit historical inventory" do
    Monitoring::Recorder.failure(statements(:one), error: "Active issue", notify: "daily")
    issue = MonitoringIssue.find_by!(seedurl: @active.seedurl)
    attributes = issue.attributes.except("id", "created_at", "updated_at")
    MonitoringIssue.create!(attributes.merge(fingerprint: "inactive-issue", seedurl: @inactive.seedurl, website_name: @inactive.name))
    get monitoring_path, params: { seedurl: "all" }
    assert_response :success
    assert_select ".monitoring-table tbody tr", count: 1
    assert_select "select[name=seedurl] option[value=?]", @inactive.seedurl, count: 0
    get monitoring_path, params: { seedurl: "all", site_scope: "inventory" }
    assert_response :success
    assert_select ".monitoring-table tbody tr", count: 2
    get monitoring_path, params: { seedurl: @inactive.seedurl }
    assert_response :success
    assert_select ".monitoring-table tbody tr", count: 1
    assert_select "select[name=seedurl] option[value=?][selected]", @inactive.seedurl, count: 1
  end

  private

  def create_site(name, seedurl, **attributes)
    Website.create!(name: name, seedurl: seedurl, graph_name: "https://example.org/#{seedurl}",
      default_language: "en", operational_status: "active", **attributes)
  end
end
