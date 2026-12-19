require "test_helper"

class WebsiteDashboardTest < ActionDispatch::IntegrationTest
  setup do
    @previous_delivery_scope = ENV[Health::DeliveryExpectation::STAGING_SCOPE_KEY]
    ENV.delete(Health::DeliveryExpectation::STAGING_SCOPE_KEY)
  end

  teardown do
    ENV[Health::DeliveryExpectation::STAGING_SCOPE_KEY] = @previous_delivery_scope
  end

  test "both dashboards show blocked refresh and independently scoped Staging acknowledgement" do
    site = websites(:one)
    site.update_columns(schedule_every_days: 1, schedule_time: Time.current.utc - 4.hours,
      last_refresh: 3.days.ago, created_at: 10.days.ago, distillator_mode: "active")
    Distillator::TransitionRuntime.stubs(:staging?).returns(true)
    Distillator::PublicationPolicy.stubs(:production_environment?).returns(false)
    ENV[Health::DeliveryExpectation::STAGING_SCOPE_KEY] = site.seedurl
    observed_at = 1.hour.ago.change(usec: 0)
    cycle = Distillator::RefreshCycle.create!(website: site, root_url: "https://example.org", status: "blocked",
      created_at: observed_at, updated_at: observed_at, queue_completed_at: observed_at)
    cycle.tasks.create!(active_job_id: SecureRandom.uuid, job_class: "RefreshWebpageJob", status: "failed")
    Message.where(artifact: site.seedurl).delete_all
    assert_equal "refresh_cycle_blocked", Health::RefreshObservation.call(website: site.reload).dig(:issue, :code)

    assert_no_difference ["Distillator::RefreshCycle.count", "MonitoringIssue.count", "Message.count", "Statement.count"] do
      %w[action information].each do |view|
        get websites_path, params: { dashboard: view, q: site.name }
        assert_response :success
        row = "tr[data-website-id='#{site.id}']"
        assert_select "#{row} [data-delivery-expectation=overdue][data-expectation-mode=staging_check]", text: /P1.*Staging check/
        if view == "action"
          assert_select "#{row} [data-action-code=refresh_cycle_blocked]"
          assert_select "#{row} a[href=?]", website_refresh_diagnostics_path(site, cycle_id: cycle.id), text: "Inspect refresh"
          assert_select "#{row} .website-action-priority--p0", text: "P0"
        else
          assert_select "#{row} [data-refresh-issue=refresh_cycle_blocked] a[href=?]", website_refresh_diagnostics_path(site, cycle_id: cycle.id)
        end
      end
      get website_path(site)
      assert_response :success
      assert_select "#website-operational-workspace [data-health-issue=refresh_cycle_blocked] a[href=?]", website_refresh_diagnostics_path(site, cycle_id: cycle.id), text: "Inspect"
      assert_select "#website-operational-workspace [data-health-issue=artsdata_acknowledgement_overdue]"
    end
    assert_not Distillator::PublicationPolicy.allowed?(site)
  end

  test "Central Action resolves equal BI by affected Event identities and exposes exact keys" do
    small = Website.create!(name: "Rank example A", seedurl: "rank-example-a", business_importance: 70)
    large = Website.create!(name: "Rank example Z", seedurl: "rank-example-z", business_importance: 70)
    actions = [[small, 10], [large, 15]].to_h do |site, count|
      [site.id, [Distillator::WebsiteActionSummary::Action.new(code: :missing_event_fields, category: :data_quality,
        priority: :p1, title: "Missing Dates", explanation: "Saved requirements", operation: :details,
        evidence: { event_count: count })]]
    end
    Distillator::WebsiteActionSummary.expects(:for_websites).returns(actions)
    get websites_path, params: { dashboard: "action", q: "rank-example-*" }
    assert_response :success
    assert_select "#website-list-intervention tr.website-index-row" do |rows|
      assert_equal [large.id, small.id], rows.map { |row| row["data-website-id"].to_i }
    end
    assert_select "tr[data-website-id='#{large.id}'] [data-ranking-key][data-affected-count='15'][data-intervention-tier='3']" do |nodes|
      assert_equal [3, 1, -70, 0, 0, -15], JSON.parse(nodes.sole["data-ranking-key"]).first(6)
      assert_equal "0", nodes.sole["tabindex"]
    end
  end

  test "business settings change only ranking and reject invalid values" do
    site = websites(:one)
    before = site.attributes.except("business_importance")
    Distillator::RolloutTransition.expects(:call).never
    get edit_website_path(site)
    assert_response :success
    assert_select "#website-business-importance form[action=?]", business_importance_website_path(site)
    patch business_importance_website_path(site), params: { business_importance: "70" }
    assert_redirected_to edit_website_path(site, anchor: "website-business-importance")
    assert_equal 70, site.reload.business_importance
    assert_equal before, site.attributes.except("business_importance")
    %w[-1 100 1.5 junk].each do |value|
      patch business_importance_website_path(site), params: { business_importance: value }
      assert_response :unprocessable_entity
      assert_equal 70, site.reload.business_importance
    end
    patch business_importance_website_path(site), params: { business_importance: "0" }
    assert_equal 0, site.reload.business_importance
  end

  test "a wildcard Accept header renders the dashboard as HTML" do
    get websites_path, params: { dashboard: "action" }, headers: { "Accept" => "*/*" }
    assert_response :success
    assert_equal "text/html", response.media_type
    assert_select "nav[aria-label='Dashboard perspective'] [aria-current=page]", text: "Action"
  end

  test "perspective, Preferred, cohort and sort are independent and the default is stored in a browser cookie" do
    site = websites(:one)
    site.update_columns(preferred: true, seedurl: "co-motion-ca", name: "Co-motion Laval")
    options = { view: "preferred", cohort: "client_sites", q: "Co-motion", sort: "name", direction: "desc" }
    get websites_path, params: options
    assert_response :success
    assert_select "nav[aria-label='Dashboard perspective'] [aria-current=page]", text: "Information"
    assert_select "nav[aria-label='Dashboard perspective'] a[href=?]", websites_path(options.merge(dashboard: "action")), text: "Action"
    assert_select "select[name=view] option[value=preferred][selected]", text: /Preferred/
    assert_select "th", text: "Discovery / stored Events"
    assert_select "a[href=?]", websites_path(options.merge(metrics: "full")), text: "Show all metrics"
    assert_select "th", text: "Inventory freshness", count: 0

    patch default_dashboard_websites_path, params: options.merge(dashboard: "action")
    assert_redirected_to websites_path(options.merge(dashboard: "action"))
    get websites_path, params: options
    assert_select "nav[aria-label='Dashboard perspective'] [aria-current=page]", text: "Action"
    assert_select "a[href*='dashboard=action'][href*='sort=name'][href*='view=preferred']", text: /Website/
    assert_select "tr.website-index-row", count: 1
    assert_select "tr[data-website-id='#{site.id}']"

    get websites_path, params: options.merge(dashboard: "information")
    assert_select "th", text: "Discovery / stored Events"
    get websites_path(format: :json), params: options.merge(dashboard: "action", action_filter: "progress")
    assert_equal [site.id], response.parsed_body.pluck("id")
  end

  test "a missing required Location links to the relevant Event statements and reads have no operational side effects" do
    site = websites(:one)
    site.update_column(:distillator_mode, "active")
    webpage = site.webpages.create!(url: "https://example.org/a-dashboard-event", rdf_uri: "urn:dashboard:no-location",
      language: "en", rdfs_class: rdfs_classes(:one))
    %i[four six].each do |property|
      source = site.sources.create!(property: properties(property), language: "en", selected: true, algorithm_value: "manual=Value")
      webpage.statements.create!(source: source, status: "ok", cache: "2027-01-04", selected_individual: true)
        .update_column(:status, "ok")
    end

    Distillator::FetchService.expects(:fetch_result).never
    Distillator::RefreshRunner.expects(:call).never
    AddWebpagesJob.expects(:perform_now).never
    assert_no_changes -> { site.reload.distillator_mode } do
      assert_no_difference ["Distillator::TransitionRun.count", "Distillator::TransitionBatch.count", "Statement.count"] do
        get websites_path, params: { dashboard: "action", action_filter: "attention", q: site.name }
      end
    end

    assert_response :success
    row = "tr[data-website-id='#{site.id}']"
    assert_select "#{row} [data-action-code=missing_event_fields]", text: /Missing Location\s+· 1 event/
    assert_select "#{row} [data-action-code=missing_event_fields] p", count: 0
    assert_select "#{row} th.website-index-name [data-resource-list-website-id='#{site.id}']", text: "No RLs configured"
    assert_select "#{row} .website-action-issue .resource-list-health", count: 0
    assert_select "#website-details-#{site.id} [aria-label='Action evidence'] li", text: /Location unavailable/
    assert_select "#{row} a[href=?]", statements_path(seedurl: site.seedurl, rdf_uri: webpage.rdf_uri), text: "Review event statements"
    assert_select "#{row} button[data-website-details][aria-controls='website-details-#{site.id}'][aria-expanded=false]"
    assert_select "a[href=?]", webpages_path(seedurl: site.seedurl, scope: "all")
  end

  test "reviewing a recommendation only prepares the existing Thorough form for one website" do
    site = websites(:one)
    site.update_column(:distillator_mode, "active")
    assert_no_difference "Distillator::TransitionBatch.count" do
      get websites_path, params: { view: "all", dashboard: "action", transition_website_id: site.id }
    end
    assert_response :success
    assert_select "input[data-transition-site]", count: 1
    assert_select "input[data-transition-site][value='#{site.id}'][checked][form=website-transition-batch]"
    assert_select "details#website-transition-panel[open]", count: 1
    assert_select "form#website-transition-batch[action=?]", distillator_transition_batches_path do
      assert_select "input[type=hidden][name=check_profile][value=thorough]"
      assert_select "select[name=check_profile]", count: 0
      assert_select "p", text: /To run a Light check, go back to the website list/
      assert_select "button[data-transition-audit]", text: "Audit selected Active sites (Thorough)"
    end
    assert_match(/may move Active sites to Shadow/, response.body)

    get websites_path, params: { view: "all", dashboard: "action" }
    assert_select "details#website-transition-panel:not([open]) form#website-transition-batch select[name=check_profile] option[value=light]"
  end

  test "active workflow progress is available even when other findings exist" do
    site = websites(:one)
    site.update_column(:distillator_mode, "active")
    old_check = Distillator::TransitionRun.request!(website: site).run
    old_check.update!(status: "failed", completed_at: Time.current, error_message: "The previous comparison was interrupted.")
    group = Distillator::TransitionBatch.request!(website_ids: [site.id], request_key: SecureRandom.uuid, workflow_action: "audit")
    workflow = group.site_transitions.sole
    intervention = websites(:two)
    interrupted = Distillator::TransitionRun.request!(website: intervention).run
    interrupted.update!(status: "failed", completed_at: Time.current, error_message: "Another site's check was interrupted.")

    get websites_path, params: { dashboard: "action", view: "all" }
    assert_response :success
    assert_select "#website-list-progress:not([open]) summary", text: /In progress \(1\).*0 running · 1 queued/m
    assert_select "#website-list-intervention[open] tr[data-website-id='#{intervention.id}']"
    assert_select "#website-list-no-action:not([open])"

    %w[all progress attention].each do |filter|
      get websites_path, params: { dashboard: "action", action_filter: filter, q: site.name, view: "all" }
      assert_response :success
      assert_select "tr.website-index-row", count: 1
      assert_select "[data-action-code=audit_in_progress]", text: /Active audit queued/
      assert_select "a[href=?]", distillator_site_transition_path(workflow), text: "Open workflow report"
      assert_select "#website-details-#{site.id} [aria-label='Action evidence'] li", text: /previous comparison was interrupted/
      assert_select "#website-list-progress[open]" if filter == "progress"
    end
    assert_equal "active", site.reload.distillator_mode
  end

  test "staging-invalid sites outside event transitions appear in the queue without selection controls" do
    resource_list = websites(:one)
    resource_list.update_columns(name: "Festival Resource List", seedurl: "festival-rlist", distillator_mode: "legacy")
    Distillator::TransitionRuntime.stubs(:staging?).returns(true)

    get websites_path, params: { dashboard: "action", action_filter: "attention", distillator_mode: "invalid_on_staging",
      view: "all", q: resource_list.name }

    assert_response :success
    assert_match(/websites are invalid on staging/, response.body)
    assert_select "tr[data-website-id='#{resource_list.id}']" do
      assert_select "[data-action-code=staging_mode]", text: "Review staging rollout mode"
      assert_select "th.website-index-name [data-resource-list-website-id='#{resource_list.id}']", text: "No RLs configured"
      assert_select ".website-action-issue .resource-list-health", count: 0
      assert_select "a[href=?]", website_path(resource_list), text: "Review website"
      assert_select "input[data-transition-site]", count: 0
    end
    assert_select "#website-details-#{resource_list.id} [aria-label='Action evidence'] li", text: /This site is in Legacy mode/
  end

  test "Information shows scheduled days and distinguishes Event and linked ResourceList rendering" do
    site = websites(:one)
    site.update_columns(name: "Rendering dashboard", schedule_every_days: 3)
    other = websites(:two)
    other.update_columns(name: "Rendering dashboard list owner", schedule_every_days: 9, schedule_time: nil)
    event_class = rdfs_classes(:one)
    list_class = RdfsClass.create!(name: "ResourceList")
    list_property = list_class.properties.create!(label: "URLs")
    DslLibraryEntry.create!(name: "RENDER_LIST", body: "renderjs_url=https://example.org/discovery")
    other.webpages.create!(url: "https://example.org/list", rdf_uri: "urn:list", rdfs_class: list_class,
      language: other.default_language, discovery_target_website: site)
    other.sources.create!(property: list_property, language: other.default_language, algorithm_value: "$$RENDER_LIST$$")
    site.webpages.create!(url: "https://example.org/event", rdf_uri: "urn:rendered-event", rdfs_class: event_class, language: site.default_language)
    event_source = site.sources.create!(property: properties(:four), language: "", render_js: true, selected: false,
      algorithm_value: "xpath=//h1")
    site.sources.create!(property: properties(:five), language: "fr", render_js: true, algorithm_value: "xpath=//h2")

    Distillator::FetchService.expects(:fetch_result).never
    %w[compact full].each do |metrics|
      get websites_path, params: { view: "all", dashboard: "information", metrics: metrics, q: "Rendering dashboard" }
      assert_response :success
      assert_select "th a[href*='sort=schedule_every_days']", text: "Schedule (days)"
      assert_select "th", text: "Configured JS"
      assert_select "tr[data-website-id='#{site.id}']" do
        assert_select "td[title^='Every 3 days']", text: "3"
        assert_select "span[aria-hidden=true]", text: "RL"
        assert_select "span[aria-hidden=true]", text: "E"
      end
      assert_select "tr[data-website-id='#{other.id}']" do
        assert_select "td[title='Not scheduled']", text: "—"
        assert_select "span[aria-hidden=true]", text: "RL"
        assert_select "span[aria-hidden=true]", text: "E", count: 0
      end
      assert_select "#website-details-#{site.id} td[colspan='#{metrics == "full" ? 13 : 9}']"
    end

    event_source.update!(render_js: false)
    get websites_path, params: { view: "all", dashboard: "information", q: site.name }
    assert_select "tr[data-website-id='#{site.id}'] span[aria-hidden=true]", text: "RL"
    assert_select "tr[data-website-id='#{site.id}'] span[aria-hidden=true]", text: "E", count: 0

    site.webpages.create!(url: "https://example.org/show#iframe", rdf_uri: "urn:iframe-event", rdfs_class: event_class, language: site.default_language)
    get websites_path, params: { view: "all", dashboard: "information", q: site.name }
    assert_select "tr[data-website-id='#{site.id}'] span[aria-hidden=true]", text: "E"

    get websites_path, params: { view: "all", dashboard: "action", q: site.name }
    assert_select "th", text: "Configured JS", count: 0
    assert_select "th", text: "Schedule (days)", count: 0
  end

  test "information dashboard makes stored Event and statement denominators discoverable" do
    site = websites(:one)
    site.webpages.create!(url: "https://example.org/dashboard-scope", rdf_uri: "urn:dashboard:scope",
      language: site.default_language, rdfs_class: rdfs_classes(:one))

    get websites_path, params: { dashboard: "information", view: "all", q: site.name }
    assert_response :success
    row = "tr[data-website-id='#{site.id}']"
    assert_select "th", text: "Discovery / stored Events"
    assert_select "#{row} .website-status-hint[title]", minimum: 2
    assert_select "#{row} .website-metric-hint[title*='Denominator: all stored Event identities']"
    assert_select "#{row} [title*='rolling 24 hours']", minimum: 1
    assert_select "#{row} .website-status-hint[tabindex='0']", minimum: 1

    get websites_path, params: { dashboard: "information", view: "all", metrics: "full", q: site.name }
    assert_response :success
    assert_select "#{row} .website-metric-hint[title*='including archived']", minimum: 1
  end

  test "recent cache text matches explain the global count and time window" do
    statements(:one).update_columns(cache: "A comedy of errors", cache_refreshed: 1.hour.ago, status: "ok")
    statements(:two).update_columns(cache: "error from an older refresh", cache_refreshed: 2.days.ago)
    statements(:three).update_columns(cache: "An ordinary value", cache_refreshed: 1.hour.ago)

    get websites_path, params: { q: websites(:two).name }
    assert_response :success
    assert_select "details.website-index-warning summary", text: "1 recent statement cache matching “error”"
    assert_select "details.website-index-warning p", text: /across all websites.*last 24 hours/
  end
end
