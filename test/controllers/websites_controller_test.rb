require 'test_helper'

class WebsitesControllerTest < ActionDispatch::IntegrationTest
  test "inventory freshness is present on the Websites dashboard and opt-in JSON" do
    get websites_url
    assert_response :success
    assert_select "th", text: "Discovery / stored Events"
    assert_select "[data-inventory-status]", text: "No event lists"

    get websites_url(format: :json)
    assert_response :success
    assert_not response.parsed_body.first.key?("inventory_freshness")
    assert_not response.parsed_body.first.key?("data_as_of")

    get websites_url(format: :json, inventory_freshness: "true")
    assert_response :success
    assert_in_delta Time.current.to_i, Time.iso8601(response.parsed_body.first.fetch("data_as_of")).to_i, 10
    inventory = response.parsed_body.first.fetch("inventory_freshness")
    assert_includes ["No event lists", "Unverified"], inventory["label"]
    assert_nil inventory["selected_event_urls_missing"]
  end

  setup do
    @website = websites(:one)
    @old_fetch_mode = ENV["DISTILLATOR_FETCH_MODE"]
    @old_override_flag = ENV["DISTILLATOR_ALLOW_ACTIVE_OVERRIDE"]
    @old_heroku_app_name = ENV["HEROKU_APP_NAME"]
    Distillator::WringerEndpoint.stubs(:current).returns(
      Distillator::WringerEndpoint::Result.new(
        compatibility_base_url: "http://compat.example",
        legacy_lookup_base_url: "http://wringer.example",
        compatibility_source: "DISTILLATOR_COMPAT_BASE_URL",
        state: :remote_configured,
        status_label: "Current Wringer: Remote configured",
        status_detail: "http://compat.example via DISTILLATOR_COMPAT_BASE_URL"
      )
    )
  end

  teardown do
    ENV["DISTILLATOR_FETCH_MODE"] = @old_fetch_mode
    ENV["DISTILLATOR_ALLOW_ACTIVE_OVERRIDE"] = @old_override_flag
    ENV["HEROKU_APP_NAME"] = @old_heroku_app_name
  end

  test "Website shows one retained archived Event Webpage count and inspection link" do
    website = Website.create!(name: "Website archive inventory", seedurl: "website-archive-inventory",
      graph_name: "https://example.org/website-archive-inventory", default_language: "en")
    old = Webpage.create!(website: website, url: "https://example.org/archive/old",
      rdf_uri: "footlight:website-archive-old", language: "en",
      rdfs_class: rdfs_classes(:one), archive_date: 2.days.ago)
    recent = Webpage.create!(website: website, url: "https://example.org/archive/recent",
      rdf_uri: "footlight:website-archive-recent", language: "fr",
      rdfs_class: rdfs_classes(:one), archive_date: 12.hours.ago)
    Webpage.create!(website: website, url: "https://example.org/archive/place",
      rdf_uri: "footlight:website-archive-place", language: "en",
      rdfs_class: rdfs_classes(:place), archive_date: 3.days.ago)
    Webpage.create!(website: website, url: "https://example.org/archive/current",
      rdf_uri: "footlight:website-archive-current", language: "en",
      rdfs_class: rdfs_classes(:one), archive_date: 4.days.from_now)

    get website_path(website)
    assert_response :success
    assert_select "#website-archived-event-inventory", count: 1 do
      assert_select "strong", text: "Archived Event webpages:"
      assert_select "a[href=?]", webpages_path(seedurl: website.seedurl, scope: "all", event_state: "archived"),
        text: "Inspect archived pages", count: 1
    end
    assert_select "#website-archived-event-inventory .website-metric-hint", text: "2"
    assert_select "#website-archived-event-inventory", text: /retained, outside the normal operating horizon/
    assert Webpage.exists?(old.id)
    assert Webpage.exists?(recent.id)
    assert_select "form[action*='delete_archived_event_webpages']", count: 0
  end

  test "Website page exposes QA copy on original sites and hides it on QA copies" do
    get website_path(@website)
    assert_response :success
    assert_select 'a[href="#website-qa-copy"]', text: "Create QA copy", count: 1
    assert_select "#website-qa-copy form[action='#{copy_for_qa_website_path(@website)}']", count: 1
    assert_select '#website-qa-copy input[name="test_copy_seedurl"]', count: 1

    copy = Websites::CreateTestCopy.call(source: @website).website
    get website_path(copy)
    assert_response :success
    assert_select 'a[href="#website-qa-copy"]', count: 0
    assert_select '#website-qa-copy', count: 0
  end

  test "QA copy action clones the original as an unscheduled test site" do
    @website.update!(seedurl: "dansedanse-ca")
    assert_difference("Website.count", 1) do
      post copy_for_qa_website_path(@website), params: { test_copy_seedurl: "dansedansetest-ca" }
      assert_response :see_other
    end
    copy = Website.find_by!(seedurl: "dansedansetest-ca")
    assert_redirected_to website_path(copy)
    assert_equal @website.id, copy.test_copy_of_website_id
    assert_nil copy.schedule_every_days
    assert_not copy.refresh_scheduled?
    assert_equal @website.webpages.count, copy.webpages.count
    assert_equal @website.sources.count, copy.sources.count
  end

  test "QA copy action rejects an existing seedurl without creating a partial clone" do
    assert_no_difference("Website.count") do
      post copy_for_qa_website_path(@website), params: { test_copy_seedurl: @website.seedurl }
      assert_response :see_other
      assert_redirected_to website_path(@website)
    end
  end

  test "should get index" do
    assert_read_only_page_does_not_fetch
    @website.update!(distillator_mode: "legacy")

    get websites_url

    assert_response :success
    assert_harmonized_table_shell
    assert_harmonized_filter_form(action: "/websites")
    assert_harmonized_apply_filters_button
    assert_harmonized_reset_filters_link(path: "/websites")
    assert_includes @response.body, "Legacy:"
    assert_includes @response.body, "Shadow:"
    assert_includes @response.body, "Active:"
    assert_select '.website-rollout-summary a', text: /Unknown:/, count: 0
    assert_includes @response.body, "La Vitrine pipeline"
    assert_includes @response.body, "Website rollout filters"
    assert_select 'details[data-operator-context-card]', 0
    assert_no_cohort_source_requests
  end

  test "preferred checkbox changes only the preference and never runs rollout or scheduling callbacks" do
    @website.update_column(:monitorable, true)
    before = @website.reload.attributes
    fingerprint = Distillator::TransitionFingerprint.call(@website)
    patch preference_website_url(@website), params: { preferred: "1", website: { schedule_every_days: 99, distillator_mode: "active" }, return_to: "/websites?q=one#website-list-unscheduled" }
    assert_response :see_other
    assert_redirected_to "/websites?q=one#website-list-unscheduled"
    assert @website.reload.preferred?
    assert_equal before.except("preferred"), @website.attributes.except("preferred")
    assert_equal fingerprint, Distillator::TransitionFingerprint.call(@website)

    patch preference_website_url(@website), params: { preferred: "0", return_to: "https://untrusted.example/" }
    assert_redirected_to websites_path
    assert_not @website.reload.preferred?
    patch preference_website_url(@website), params: { preferred: "anything" }
    assert_response :bad_request
    assert_not @website.reload.preferred?
  end

  test "website monitoring can be enabled and disabled without changing its rollout mode" do
    @website.update!(distillator_mode: "shadow")
    get edit_website_path(@website)
    assert_select "#website-monitoring input[type=checkbox][name='website[monitorable]']"

    assert_no_difference -> { @website.rollout_events.count } do
      patch website_path(@website), params: { website: { monitorable: "1" } }
      assert_redirected_to @website
      assert @website.reload.monitorable?
      patch website_path(@website), params: { website: { monitorable: "0" } }
      assert_redirected_to @website
      assert_not @website.reload.monitorable?
    end
    assert_equal "shadow", @website.distillator_mode
  end

  test "seed URLs excluded from website monitoring stay disabled" do
    @website.update!(seedurl: "test-excluded")
    get edit_website_path(@website)
    assert_select "#website-monitoring input[type=checkbox]", count: 0

    patch website_path(@website), params: { website: { monitorable: "1" } }
    assert_redirected_to @website
    assert_not @website.reload.monitorable?
  end

  test "Preferred view cuts across categories and keeps normal filter and sort behavior" do
    @website.update_columns(preferred: true, name: "Alpha preferred", schedule_every_days: 0)
    other = Website.create!(name: "Beta preferred Test", seedurl: "preferred-test", graph_name: "https://example.org/preferred", default_language: "fr", preferred: true)
    get websites_url, params: { view: "preferred", sort: "name", direction: "desc", site_scope: "inventory" }
    assert_response :success
    assert_select '.website-index-row', count: 2
    assert_select '#website-list-preferred', text: "Preferred (2)"
    assert_select '.website-index-category', count: 0
    assert_select '.website-index-preference input[type="checkbox"][checked]', count: 2
    assert_operator @response.body.index(other.name), :<, @response.body.index(@website.name)
    assert_select 'form[action="/websites"] select[name="view"] option[value="preferred"][selected]', count: 1
    get websites_url, params: { view: "preferred", q: "Alpha preferred", site_scope: "inventory" }
    assert_select '.website-index-row', count: 1
    assert_select 'a[href=?]', websites_path(view: "preferred", site_scope: "inventory"), text: "Reset filters"
  end

  test "Preferred default is remembered per browser with an explicit All override and JSON unaffected" do
    @website.update_column(:preferred, true)
    patch default_view_websites_url, params: { view: "preferred" }
    assert_response :see_other
    assert_redirected_to websites_path(view: "preferred")
    get websites_url
    assert_select '#website-list-preferred', count: 1
    assert_select '.website-index-row', count: 1
    assert_select '#website-default-preferred[checked]', count: 1
    get websites_url, params: { view: "all" }
    assert_select '#website-list-scheduled', count: 1
    assert_select '.website-index-row', count: OperatorWebsiteScope.relation.count
    assert_select 'a[href="/websites?view=all"]', text: "Reset filters"
    get websites_url(format: :json)
    assert_equal Website.count, JSON.parse(@response.body).size
    patch default_view_websites_url, params: { view: "all" }
    get websites_url
    assert_select '#website-list-preferred', count: 0
    assert_select '#website-default-preferred[checked]', count: 0
  end

  test "empty preferred list explains how to add sites and invalid views cannot be saved" do
    get websites_url, params: { view: "preferred" }
    assert_select '.website-index-row', count: 0
    assert_includes @response.body, "No preferred sites in this view"
    patch default_view_websites_url, params: { view: "https://untrusted.example/" }
    assert_response :bad_request
    get websites_url, params: { view: "invalid" }
    assert_redirected_to websites_path
  end

  test "overview shows compact rows with hidden detail panels and no per-site readiness calculation" do
    Distillator::ShadowSiteSummary.expects(:call).never
    assert_read_only_page_does_not_fetch
    get websites_url

    assert_response :success
    Nokogiri::HTML(@response.body).css('.website-index-table').each do |table|
      assert_equal 9, table.css('thead th').length
    end
    assert_select '.website-index-row', count: OperatorWebsiteScope.relation.count
    assert_select 'tr.website-index-detail-row[hidden]', count: OperatorWebsiteScope.relation.count
    assert_select 'button[data-website-details][aria-expanded="false"][hidden]', count: OperatorWebsiteScope.relation.count
    assert_select 'select[name="distillator_mode"]', count: 0
    assert_select "details.website-index-preferences:not([open]) #website-default-preferred", count: 1
    assert_select "details.website-index-advanced select[name=validation]", count: 1
    assert_select "details#website-transition-panel:not([open])", count: 1
    assert_select 'select[name="cohort"]', count: 1
    assert_select '.website-index-advanced:not([open])', count: 1
    assert_select '.website-index-row .webpage-summary-cell', count: 0
    assert_select '.website-index-detail-row .webpage-summary-cell', count: OperatorWebsiteScope.relation.count
    assert_select '.website-index-detail-row .website-index-operations a', text: "Sources", count: OperatorWebsiteScope.relation.count
  end

  test "website search matches seedurl and mode chips preserve the other filters" do
    website = Website.create!(name: "A different display name", seedurl: "unique-search-key",
      graph_name: "https://example.org/search", default_language: "fr", distillator_mode: "shadow")
    get websites_url, params: { q: "UNIQUE-SEARCH-KEY", default_language: "fr", sort: "name", direction: "desc" }

    assert_response :success
    assert_select '.website-index-row', count: 1
    assert_select '.website-index-row th a', text: website.name
    link = Nokogiri::HTML(@response.body).at_css('.website-rollout-summary a.website-rollout-summary-link')
    query = Rack::Utils.parse_nested_query(URI.parse(link['href']).query)
    assert_equal "UNIQUE-SEARCH-KEY", query["q"]
    assert_equal "fr", query["default_language"]
    assert_equal "desc", query["direction"]
    assert_select '.website-index-advanced[open]', count: 1
  end

  test "cohort and mode filters compose without losing sorting or raising an array query error" do
    chosen = Website.create!(name: "Vieux Noranda", seedurl: "petittheatre-org", graph_name: "https://example.org/pilot", default_language: "fr", distillator_mode: "shadow")
    Website.create!(name: "Hector legacy", seedurl: "hector-charland-com", graph_name: "https://example.org/legacy", default_language: "fr", distillator_mode: "legacy")
    get websites_url, params: { cohort: "lavitrine_pipeline", distillator_mode: "shadow", sort: "webpages_count", direction: "desc" }

    assert_response :success
    assert_select '.website-index-row', count: 1
    assert_select '.website-index-row th a', text: chosen.name
    assert_select 'a[aria-current="page"]', text: /Shadow:/
  end

  test "no-match results explain the empty state and keep reset available" do
    get websites_url, params: { q: "no-such-site-987654" }
    assert_response :success
    assert_select '.website-index-row', count: 0
    assert_includes @response.body, "No websites match these filters"
    assert_harmonized_reset_filters_link(path: "/websites")
  end

  test "scheduled list is the default and other categories including manual French site are collapsed" do
    scheduled = Website.create!(name: "Scheduled venue", seedurl: "scheduled-venue", graph_name: "https://example.org/scheduled", default_language: "fr", schedule_every_days: 1)
    manual = Website.create!(name: "Manual French", seedurl: "footlight-manual-fr", graph_name: "https://example.org/manual", default_language: "fr")
    trial = Website.create!(name: "Code Snippet Test Site", seedurl: "code-snippet-test", graph_name: "https://example.org/test", default_language: "fr", schedule_every_days: 1)
    entity = Website.create!(name: "SPEC Artists", seedurl: "spec-qc-ca-people", graph_name: "https://example.org/people", default_language: "fr")
    get websites_url, params: { site_scope: "inventory" }

    assert_response :success
    assert_select "#website-list-scheduled + .website-index-table-scroll .website-index-row[data-website-id='#{scheduled.id}']", count: 1
    { templates: manual, tests: trial, entities: entity }.each do |category, website|
      assert_select "#website-list-#{category} .website-index-row[data-website-id='#{website.id}']", count: 1
      assert_select "#website-list-#{category}[open]", count: 0
      assert_select ".website-index-row[data-website-id='#{website.id}']", count: 1
    end
  end

  test "QA copies appear under Test sites and are excluded from bulk transition selection" do
    original = Website.create!(name: "Amphithéâtre COGECO", seedurl: "amphitheatrecogeco-com",
      graph_name: "https://example.org/amphitheatre", default_language: "fr", schedule_every_days: 1)
    copy = Website.create!(name: "Amphithéâtre COGECO [QA copy]",
      seedurl: "amphitheatrecogecotest-com", graph_name: "https://example.org/amphitheatre-qa",
      default_language: "fr", test_copy_of_website: original, distillator_mode: "shadow")
    get websites_url
    assert_response :success
    assert_select ".website-index-row[data-website-id='#{copy.id}']", count: 0

    get websites_url, params: { site_scope: "tests" }
    assert_response :success
    assert_select "#website-list-tests .website-index-row[data-website-id='#{copy.id}']", count: 1
    assert_select "#website-list-unscheduled .website-index-row[data-website-id='#{copy.id}']", count: 0
    assert_select "#website-transition-#{copy.id}", count: 0
    assert_equal "shadow", copy.reload.distillator_mode
    assert_nil copy.schedule_every_days
  end

  test "ResourceList group test is visible from filtered Sources and shows evidence of a passing run" do
    website = Website.create!(name: "Test diagnostic site", seedurl: "test-diagnostic-com",
      graph_name: "https://example.org/diagnostic", default_language: "en", distillator_mode: "shadow")
    run = ResourceListTestRun.create!(website: website, status: "passed", started_at: 1.minute.ago,
      completed_at: Time.current, details: {
        page_count: 1, sources_passed: 3, sources_total: 3, discovered_urls: 1,
        errors: [], import_authorized: false,
        pages: [{ webpage_id: 123, language: "en", url: "https://example.org/calendar",
          status: "passed", results: {
            "Webpage URL List" => { source_id: 321, status: "passed", count: 1,
              values: ["https://example.org/event-one"] },
            "URI List" => { source_id: 322, status: "passed", count: 1,
              values: ["footlight:test-diagnostic-com_event-one"] },
            "RDF Class" => { source_id: 323, status: "passed", count: 1, values: ["Event"] }
          } }] })

    get sources_url, params: { seedurl: website.seedurl, rdfs_class: "ResourceList", per_page: 100 }
    assert_response :success
    assert_select "#resource-list-group-actions form[action=?][method=post]",
      run_resource_list_test_website_path(website), count: 1
    assert_select "#resource-list-group-actions a[href=?]", resource_list_test_website_path(website)

    get resource_list_test_website_url(website)
    assert_response :success
    assert_select "#resource-list-group-report", 1
    assert_select "h2", text: /Passed/
    assert_includes response.body, "https://example.org/event-one"
    assert_includes response.body, "footlight:test-diagnostic-com_event-one"
    assert_includes response.body, "Inspect 1 values"
    assert_includes response.body, "Import authorized:"
    assert_equal "passed", run.reload.status
  end

  test "Check pairing shows recent diagnostic candidate keys without altering saved evidence" do
    site = Website.create!(name: "Recent diagnostic", seedurl: "recent-diagnostic-com",
      graph_name: "https://example.org/recent-diagnostic", default_language: "en", distillator_mode: "shadow")
    details = {
      configuration_digest: ResourceLists::DiscoveryConfiguration.digest(site),
      verdicts: { extraction: "passed" },
      pages: %w[en fr].each_with_index.map do |language, i|
        { webpage_id: 9400 + i, language: language, status: "passed", results: {
          "Webpage URL List" => { values: ["https://example.org/#{language}/event"] },
          "URI List" => { values: ["http://kg.footlight.io/resource/recent-diagnostic-com_shared"] },
          "RDF Class" => { values: ["Event"] }
        } }
      end
    }
    ResourceListTestRun.create!(website: site, status: "passed", details: details,
      started_at: 1.minute.ago, completed_at: Time.current)

    get check_pairing_website_url(site)
    assert_response :success
    assert_select "#live-diagnostic-pairing", 1
    assert_select "#live-diagnostic-pairing td", text: /Candidate pair/i
    assert_select "#live-diagnostic-pairing .pairing-live-scroll", 1
    assert_select "#live-diagnostic-pairing table.pairing-live-table", 1
    assert_select "#live-diagnostic-pairing th", text: "Event"
    assert_select "#live-diagnostic-pairing a", text: "English page"
    assert_select "#live-diagnostic-pairing a", text: "French page"
    assert_select "#live-diagnostic-pairing details summary", text: "Technical evidence"
    assert_select "#live-diagnostic-pairing th .pairing-density-switch", text: /Tight/, count: 1
    assert_select "#live-diagnostic-pairing th .pairing-density-switch[aria-label=?]",
      "Switch to tight pairing rows", count: 1
    get check_pairing_website_url(site), params: { density: "tight" }
    assert_response :success
    assert_select "#website-check-pairing.pairing-review-page--tight", 1
    assert_select "#live-diagnostic-pairing th .pairing-density-switch", text: /Relaxed/, count: 1
    assert_select "#live-diagnostic-pairing th .pairing-density-switch[aria-label=?]",
      "Switch to relaxed pairing rows", count: 1
    assert_select "h2", text: /ResourceList reconciliation/
    assert_includes response.body, "not the saved Statement caches"
    assert_includes response.body, "Import authorized: No"
  end

  test "ResourceList group test action queues a diagnostic, never Strict import" do
    site = Website.create!(name: "Diagnostic action", seedurl: "diagnostic-action-com",
      graph_name: "https://example.org/diagnostic-action", default_language: "en",
      distillator_mode: "shadow")
    StrictPairingVerificationJob.expects(:perform_later).never
    AddWebpagesJob.expects(:perform_later).never
    ResourceListGroupTestJob.expects(:perform_later).once

    assert_difference "ResourceListTestRun.count", 1 do
      post run_resource_list_test_website_url(site)
    end
    assert_redirected_to resource_list_test_website_path(site)
    assert_equal "queued", ResourceListTestRun.latest_for(site).status
  end

  test "repeated diagnostic requests reuse the in-progress run" do
    run = ResourceListTestRun.create!(website: @website, status: "queued")
    ResourceListGroupTestJob.expects(:perform_later).never
    assert_no_difference("ResourceListTestRun.count") { post run_resource_list_test_website_url(@website) }
    assert_redirected_to resource_list_test_website_path(@website)
    assert_equal "queued", run.reload.status
  end

  test "dynamic discovery queues a bounded explicit plan without changing Sources" do
    site = Website.create!(name: "Dynamic request", seedurl: "dynamic-request", default_language: "en",
      graph_name: "https://example.org/dynamic-request", distillator_mode: "shadow")
    list = site.webpages.create!(url: "https://example.org/calendar?page=1", language: "en",
      rdf_uri: "urn:dynamic:request", rdfs_class: RdfsClass.find_or_create_by!(name: "ResourceList"))
    config = { list.id.to_s => { "page_parameter" => "page", "max_pages" => 3,
      "next_xpath" => "//a[@rel='next']/@href", "terminal_xpath" => "//button[@disabled]" } }
    ResourceListGroupTestJob.expects(:perform_later).once
    assert_no_difference ["Webpage.count", "Source.count", "Statement.count"] do
      assert_difference("ResourceListTestRun.count", 1) do
        post run_resource_list_test_website_url(site), params: { dynamic_lists: JSON.generate(config) }
      end
    end
    assert_redirected_to resource_list_test_website_path(site)
    assert_equal config, ResourceListTestRun.latest_for(site).details.dig("request", "dynamic_lists")
    get resource_list_test_website_url(site)
    assert_select "#dynamic-resource-list-request textarea[name=dynamic_lists]", 1
  end

  test "invalid dynamic plans and unavailable discovery snapshots cannot enqueue work" do
    ResourceListGroupTestJob.expects(:perform_later).never
    StrictPairingVerificationJob.expects(:perform_later).never
    assert_no_difference("ResourceListTestRun.count") do
      post run_resource_list_test_website_url(@website), params: { dynamic_lists: '{"not-a-page":{}}' }
    end
    assert_redirected_to resource_list_test_website_path(@website)
    @website.update!(pairing_verification_mode: "strict")
    post run_strict_pairing_website_url(@website), params: { discovery_run_id: 99999999 }
    assert_redirected_to resource_list_test_website_path(@website)
    assert_match(/complete bilingual discovery/, flash[:alert])
  end

  test "ResourceList status polling is a lightweight read-only GET" do
    run = ResourceListTestRun.create!(website: @website, status: "running")
    ResourceLists::GroupTest.expects(:call).never
    ResourceLists::DiscoveryConfiguration.expects(:digest).never
    ResourceListGroupTestJob.expects(:perform_later).never
    assert_no_difference ["ResourceListTestRun.count", "Statement.count", "Webpage.count"] do
      get resource_list_test_website_url(@website, format: :json)
    end
    assert_response :success
    assert_equal({ "run_id" => run.id, "status" => "running" }, response.parsed_body)
    assert_equal "no-store", response.headers["Cache-Control"]
  end

  test "retrying diagnostics recovers an interrupted guarded run before queuing its replacement" do
    run = ResourceListTestRun.create!(website: @website, status: "running", started_at: 1.minute.ago,
      details: { execution_guard: ResourceListTestRun::EXECUTION_GUARD })
    ResourceListGroupTestJob.expects(:perform_later).once
    assert_difference("ResourceListTestRun.count", 1) { post run_resource_list_test_website_url(@website) }
    assert_redirected_to resource_list_test_website_path(@website)
    assert_equal "failed", run.reload.status
    assert_equal "queued", ResourceListTestRun.latest_for(@website).status
  end

  test "Resource List websites are listed separately and excluded from event transition selection" do
    site = Website.create!(name: "Gatineau preprocessing", seedurl: "gatineau-cloud-RList", graph_name: "https://example.org/lists", default_language: "fr", schedule_every_days: 1)
    get websites_url
    assert_response :success
    assert_select "#website-list-resource_lists .website-index-row[data-website-id='#{site.id}']", count: 1
    assert_select "#website-list-resource_lists[open]", count: 0
    assert_select "#website-transition-#{site.id}", count: 0
    assert_equal 1, site.reload.schedule_every_days
  end

  test "clearing or zeroing a saved schedule moves the site to Unscheduled and restoring it moves it back" do
    website = Website.create!(name: "Schedule movement", seedurl: "schedule-movement", graph_name: "https://example.org/movement", default_language: "fr", distillator_mode: "shadow", schedule_every_days: 1)
    [0, "", 2].each do |days|
      patch website_url(website), params: { website: { schedule_every_days: days, distillator_mode: "shadow" } }
      assert_response :redirect
      get websites_url
      assert_response :success
      category = days == 2 ? "scheduled" : "unscheduled"
      selector = category == "scheduled" ? "#website-list-scheduled + .website-index-table-scroll" : "#website-list-unscheduled"
      assert_select "#{selector} .website-index-row[data-website-id='#{website.id}']", count: 1
    end
  end

  test "search reveals matching category automatically without reclassifying or changing its schedule" do
    website = Website.create!(name: "Searchable test feed", seedurl: "searchable-test-feed", graph_name: "https://example.org/search-test", default_language: "fr", schedule_every_days: 3)
    get websites_url, params: { q: "searchable-test-feed", site_scope: "tests" }
    assert_response :success
    assert_select '#website-list-tests[open] .website-index-row', count: 1
    assert_equal 3, website.reload.schedule_every_days
    assert_select '#website-list-tests th a[href*="sort=name"][href$="#website-list-tests"]', count: 1
  end

  test "websites index renders typed webpage summary cell with scoped links" do
    website = Website.create!(
      name: "Typed dashboard website",
      seedurl: "typed-dashboard-website",
      graph_name: "https://example.org/typed-dashboard-website",
      default_language: "en"
    )

    resource_list_class = RdfsClass.create!(name: "ResourceList")
    web_page_class = RdfsClass.create!(name: "WebPage")
    other_class = RdfsClass.create!(name: "Thingish")

    publishable_page = Webpage.create!(url: "https://example.org/events/dashboard", language: "en", rdf_uri: "rdf:dashboard:event", rdfs_class: rdfs_classes(:one), website: website)
    create_publishable_statements_for(publishable_page)
    Webpage.create!(url: "https://example.org/events/dashboard-blocked", language: "en", rdf_uri: "rdf:dashboard:event:blocked", rdfs_class: rdfs_classes(:one), website: website)
    Webpage.create!(url: "footlight:dashboard:person", language: "en", rdf_uri: "rdf:dashboard:person", rdfs_class: rdfs_classes(:person), website: website)
    Webpage.create!(url: "footlight:dashboard:place", language: "en", rdf_uri: "rdf:dashboard:place", rdfs_class: rdfs_classes(:place), website: website)
    Webpage.create!(url: "https://example.org/resources/dashboard", language: "en", rdf_uri: "rdf:dashboard:resource-list", rdfs_class: resource_list_class, website: website)
    Webpage.create!(url: "https://example.org/pages/dashboard", language: "en", rdf_uri: "rdf:dashboard:webpage", rdfs_class: web_page_class, website: website)
    Webpage.create!(url: "footlight:dashboard:other", language: "en", rdf_uri: "rdf:dashboard:other", rdfs_class: other_class, website: website)

    get websites_url, params: { q: "Typed dashboard website", metrics: "full" }

    assert_response :success
    assert_select "thead a[href*='sort=event_pages_count']", text: /Event pages/
    assert_select "thead a[href*='sort=publishable_event_percentage']", text: /% Publishable/
    assert_select "tr.website-index-row a[href=?]", webpages_path(seedurl: website.seedurl, scope: "all", rdfs_class: "Event", archive_state: "active"), text: "2"
    assert_select "tr.website-index-row .website-metric-hint[title*='publishable stored Event identities']", text: "50%"
    assert_select "tr.website-index-detail-row a[href=?]", webpages_path(seedurl: website.seedurl, scope: "all", rdfs_class: "Event", archive_state: "active", publishable: true), text: "1/2 publishable"
    assert_includes @response.body, "7 total"
    assert_includes @response.body, "4 public"
    assert_includes @response.body, "3 internal"
    assert_includes @response.body, "E2"
    assert_includes @response.body, "Pe1"
    assert_includes @response.body, "Pl1"
    assert_includes @response.body, "R1"
    assert_includes @response.body, "W1"
    assert_includes @response.body, "O1"
    assert_includes @response.body, "1 publishable"
    assert_includes @response.body, "6 not publishable"
    assert_match %r{/webpages\?(seedurl=#{website.seedurl}&amp;url_kind=public|url_kind=public&amp;seedurl=#{website.seedurl})}, @response.body
    assert_match %r{/webpages\?(seedurl=#{website.seedurl}&amp;rdfs_class=Event|rdfs_class=Event&amp;seedurl=#{website.seedurl})}, @response.body
    assert_match %r{/webpages\?(seedurl=#{website.seedurl}&amp;publishable=true|publishable=true&amp;seedurl=#{website.seedurl})}, @response.body

    get websites_url(format: :json), params: { q: "Typed dashboard website" }
    assert_response :success
    assert_equal({ "webpages" => 7, "event_pages" => 2, "publishable_event_pages" => 1, "publishable_event_percentage" => 50.0 },
      response.parsed_body.sole.slice("webpages", "event_pages", "publishable_event_pages", "publishable_event_percentage"))
  end

  test "a French title can make a bilingual event publishable while its English title needs attention" do
    website = Website.create!(name: "Shared bilingual event", seedurl: "shared-bilingual-event", default_language: "fr",
      graph_name: "https://example.org/shared-bilingual-event", preferred: true)
    french = website.webpages.create!(url: "https://example.org/fr/event", language: "fr", rdf_uri: "urn:shared:event",
      rdfs_class: rdfs_classes(:one))
    english = website.webpages.create!(url: "https://example.org/en/event", language: "en", rdf_uri: french.rdf_uri,
      rdfs_class: rdfs_classes(:one))
    create_publishable_statements_for(french)
    website.sources.find_by!(property: properties(:four)).update!(language: "fr")
    translation = website.sources.create!(property: properties(:four), language: "en", selected: true, algorithm_value: "manual=English title")
    english.statements.create!(source: translation, cache: "English title", status: "ok", selected_individual: true)
      .update_columns(cache: nil, status: "problem")

    get websites_url, params: { q: website.name, metrics: "full" }
    assert_response :success
    assert_select "tr.website-index-row .website-metric-hint[title*='publishable stored Event identities']", text: "100%"
    assert_select "tr.website-index-detail-row dt", text: "Bilingual coverage"
    assert_select "tr.website-index-detail-row dd", text: /100%.*1\/1 events with pages in EN \+ FR/m
    assert_select "tr.website-index-detail-row dd", text: "1/1 events without a usable EN title"
    assert_select "tr.website-index-detail-row dd", text: /without a usable FR title/, count: 0
    assert_select "tr.website-index-detail-row dd", text: /1\/2 publishable.*50%/m

    get websites_url(format: :json), params: { q: website.name }
    assert_response :success
    row = response.parsed_body.sole
    assert_equal 50.0, row["publishable_event_page_percentage"]
    assert_equal 100.0, row["publishable_event_resource_percentage"]
    assert_equal 1, row["event_resources"]
    assert_equal 1, row["publishable_event_resources"]
    assert_equal 1, row["fully_localized_event_resources"]
  end

  test "event count and publishable percentage sort on Event pages with undefined percentages last" do
    person_only, blocked, ready = %w[people blocked ready].map do |kind|
      Website.create!(name: "Event metric #{kind}", seedurl: "event-metric-#{kind}", default_language: "en",
        graph_name: "https://example.org/event-metric-#{kind}", preferred: true)
    end
    3.times do |i|
      person_only.webpages.create!(url: "https://example.org/people/#{i}", rdf_uri: "rdf:people:#{i}", rdfs_class: rdfs_classes(:person), language: "en")
    end
    2.times do |i|
      blocked.webpages.create!(url: "https://example.org/blocked/#{i}", rdf_uri: "rdf:blocked:#{i}", rdfs_class: rdfs_classes(:one), language: "en")
    end
    page = ready.webpages.create!(url: "https://example.org/ready", rdf_uri: "rdf:ready", rdfs_class: rdfs_classes(:one), language: "en")
    create_publishable_statements_for(page)

    [["event_pages_count", "asc", [person_only, ready, blocked]],
     ["event_pages_count", "desc", [blocked, ready, person_only]],
     ["publishable_event_percentage", "asc", [blocked, ready, person_only]],
     ["publishable_event_percentage", "desc", [ready, blocked, person_only]]].each do |sort, direction, expected|
      get websites_url, params: { q: "Event metric", view: "preferred", metrics: "full", sort: sort, direction: direction }
      assert_response :success
      rows = Nokogiri::HTML(response.body).css("tr.website-index-row")
      assert_equal expected.map(&:id), rows.map { |row| row["data-website-id"].to_i }
      assert_select "tr.website-index-row[data-website-id='#{person_only.id}'] span[title='No event resources']", text: "—"
      assert_select "tr.website-index-row[data-website-id='#{blocked.id}'] .website-metric-hint[title*='publishable stored Event identities']", text: "0%"
    end
  end

  test "should get new" do
    get new_website_url
    assert_response :success
    assert_includes @response.body, 'name="website[distillator_mode]"'
    assert_includes @response.body, ">Legacy<"
    assert_includes @response.body, ">Shadow<"
    assert_includes @response.body, ">Active<"
    assert_includes @response.body, "Wringer serves production."
    assert_includes @response.body, "Wringer serves production while Condenser is checked in the background."
    assert_includes @response.body, "Condenser serves production while Wringer stays available for diagnostics."
    assert_not_includes @response.body, "new cache"
    assert_not_includes @response.body, ">internal<"
  end

  test "should create website" do
    assert_difference('Website.count') do
      post websites_url, params: { website: { name: "New QA website", seedurl: "created-website-qa", graph_name: "https://example.org/created-website-qa", default_language: "en", distillator_mode: "shadow" } }
    end

    assert_redirected_to website_url(Website.last)
    assert_equal "shadow", Website.last.distillator_mode
  end

  test "should show website" do
    assert_read_only_page_does_not_fetch
    stub_remote_wringer_endpoint
    @website.update!(distillator_mode: "shadow")
    Distillator::TransitionCheckRunner.expects(:call).never
    Distillator::RefreshRunner.expects(:call).never
    ExportArtsdataService.expects(:call).never
    ExportArtsdataService.expects(:production_equivalent).never
    get website_url(@website)
    assert_response :success
    assert_select 'details[data-operator-context-card]', 0
    assert_includes @response.body, "Transition verdict"
    assert_includes @response.body, "Not checked: Run a transition check to establish paired extraction evidence."
    assert_includes @response.body, "Statements missing | Export missing | Fetch missing"
    assert_includes @response.body, "Shadow"
    assert_includes @response.body, "Latest transition report"
    assert_includes @response.body, "Run transition batch check"
    assert_includes @response.body, "A status page follows the run and opens its completed report automatically."
    assert_includes @response.body, "Open cache diagnostics"
    assert_includes @response.body, "Inspect publishable event pages"
    assert_select "input[name='website_id'][value='#{@website.id}']"
    assert_includes @response.body, CGI.escapeHTML(website_path(@website, anchor: "website-batch-jobs-transition"))
    assert_includes @response.body, distillator_shadow_report_site_path(@website, anchor: "transition-report-summary")
    assert_includes @response.body, "Operations"
    assert_includes @response.body, "Drill-down links"
    assert_select '#website-batch-jobs-transition input[type=submit][value="Run transition batch check"]', count: 1
    assert_equal 1, @response.body.scan("A status page follows the run and opens its completed report automatically.").size
    assert_equal 1, @response.body.scan("Latest transition report").size
    assert_not_includes @response.body, "Queue transition check"
    assert_includes @response.body, "Danger zone"
    assert_includes @response.body, "Edit"
    assert_not_includes @response.body, "Back"
    assert_not_includes @response.body, "/distillator/cache/preview?uri=#{CGI.escape(@website.seedurl)}"
    assert_equal "shadow", @website.reload.distillator_mode
    assert_no_cohort_source_requests
  end

  test "websites index shows la vitrine badge for cohort sites and not for non cohort sites" do
    cohort = Website.create!(
      name: "Hector Charland",
      seedurl: "hector-charland-com",
      graph_name: "http://example.com/tout-culture",
      default_language: "en",
      distillator_mode: "shadow"
    )
    non_cohort = Website.create!(
      name: "Outside Feed",
      seedurl: "outside-feed",
      graph_name: "http://example.com/outside-feed",
      default_language: "en",
      distillator_mode: "shadow"
    )

    get websites_url, params: { q: "Feed" }

    assert_response :success
    assert_includes @response.body, non_cohort.name
    assert_not_includes @response.body, cohort.name

    get websites_url, params: { q: "Hector" }

    assert_response :success
    assert_includes @response.body, cohort.name
    assert_includes @response.body, "La Vitrine pipeline"
    assert_no_cohort_source_requests
  end

  test "websites index filters by la vitrine cohort" do
    cohort = Website.create!(
      name: "Hector Charland",
      seedurl: "hector-charland-com",
      graph_name: "http://example.com/tout-culture",
      default_language: "en",
      distillator_mode: "shadow"
    )
    non_cohort = Website.create!(
      name: "Outside Feed",
      seedurl: "outside-feed",
      graph_name: "http://example.com/outside-feed",
      default_language: "en",
      distillator_mode: "shadow"
    )

    get websites_url, params: { cohort: "lavitrine_pipeline" }

    assert_response :success
    assert_includes @response.body, cohort.name
    assert_not_includes @response.body, non_cohort.name
    assert_includes @response.body, 'name="cohort"'
    assert_no_cohort_source_requests
  end

  test "client cohort filter shows only listed sites and retains overlapping La Vitrine membership" do
    client = Website.create!(name: "Minotaure", seedurl: "minotaure-ca",
      graph_name: "https://example.org/minotaure", default_language: "fr", distillator_mode: "shadow")
    Website.create!(name: "Outside Feed", seedurl: "unrelated-site",
      graph_name: "https://example.org/other", default_language: "fr", distillator_mode: "shadow")

    get websites_url, params: { cohort: "client_sites", q: "Minotaure" }

    assert_response :success
    assert_select '.website-index-row', count: 1
    assert_select '.website-index-row th a', text: client.name
    assert_select 'select[name="cohort"] option[value="client_sites"][selected]', count: 1
    assert_includes @response.body, "Client sites"
    assert_includes @response.body, "La Vitrine pipeline"
    assert_no_cohort_source_requests
  end

  test "website show shows la vitrine badge without external requests" do
    website = Website.create!(
      name: "Hector Charland",
      seedurl: "hector-charland-com",
      graph_name: "http://example.com/tout-culture",
      default_language: "en",
      distillator_mode: "shadow"
    )

    get website_url(website)

    assert_response :success
    assert_includes @response.body, "La Vitrine pipeline"
    assert_no_cohort_source_requests
  end

  test "website show renders active rollout badge without exposing internal wording" do
    assert_read_only_page_does_not_fetch
    @website.update!(distillator_mode: "active")

    get website_url(@website)

    assert_response :success
    assert_includes @response.body, "Active"
    assert_includes @response.body, "Condenser"
    assert_includes @response.body, "Rollback to Legacy Wringer"
    assert_not_includes @response.body, "internal"
  end

  test "website show does not render stale rollout warning copy" do
    assert_read_only_page_does_not_fetch
    @website.update!(distillator_mode: "legacy")

    get website_url(@website)

    assert_response :success
    assert_includes @response.body, "Move to shadow"
    refute_includes @response.body, "Legacy mode keeps Wringer as the active fetch path."
  end

  test "website show for legacy shows simple transition controls when override is allowed" do
    assert_read_only_page_does_not_fetch
    @website.update!(distillator_mode: "legacy")

    get website_url(@website)

    assert_response :success
    assert_includes @response.body, "Move to shadow"
    assert_includes @response.body, "Run transition batch check"
    assert_includes @response.body, "Activate anyway"
    assert_includes @response.body, "Use after manual inspection or on staging. Records current blockers and reason."
  end

  test "website show for shadow shows readiness summary and transition check" do
    assert_read_only_page_does_not_fetch
    @website.update!(distillator_mode: "shadow")

    get website_url(@website)

    assert_response :success
    assert_includes @response.body, "Run transition batch check"
    assert_includes @response.body, "Latest transition report"
    assert_includes @response.body, "Drill-down links"
  end

  test "website show displays latest transition evidence timestamp when recorded" do
    website = ready_shadow_website(seedurl: "website-show-latest-evidence")

    get website_url(website)

    assert_response :success
    assert_equal 1, @response.body.scan("Latest transition evidence:").size
    refute_includes @response.body, "Transition check queued. Waiting for all phases to finish."
  end

  test "website show displays not recorded when no transition evidence exists" do
    website = Website.create!(
      name: "No evidence website",
      seedurl: "no-evidence-website",
      graph_name: "https://example.org/no-evidence-website",
      default_language: "en",
      distillator_mode: "shadow"
    )

    get website_url(website)

    assert_response :success
    assert_includes @response.body, "Latest transition evidence: Not recorded yet."
  end

  test "website show displays pending batch check message until newer evidence exists" do
    website = ready_shadow_website(seedurl: "website-show-pending-evidence")

    website.request_transition_batch_check!

    get website_url(website)

    assert_response :success
    assert_includes @response.body, "Transition check queued. Waiting for all phases to finish."
    refute_includes @response.body, "Latest transition evidence:"
  end

  test "website show for shadow ready site shows promote to active action" do
    assert_read_only_page_does_not_fetch
    website = ready_shadow_website(seedurl: "shadow-ready-show")

    get website_url(website)

    assert_response :success
    assert_includes @response.body, "Promote to active"
    assert_includes @response.body, "Ready: all transition checks passed."
    assert_includes @response.body, "Statements passed | Export passed | Fetch passed"
    assert_not_includes @response.body, "Cannot promote yet"
  end

  test "website show for shadow blocked site shows blockers and transition check" do
    assert_read_only_page_does_not_fetch
    website = blocked_shadow_website(seedurl: "shadow-blocked-show")

    get website_url(website)

    assert_response :success
    assert_includes @response.body, "Cannot promote yet"
    assert_includes @response.body, "Cannot activate yet: statements check failed."
    assert_includes @response.body, "Run transition batch check"
  end

  test "website show for review-needed shadow site shows activate after review instead of promote or activate anyway" do
    assert_read_only_page_does_not_fetch
    website = Website.create!(
      name: "Review activation site",
      seedurl: "review-activation-site",
      graph_name: "https://example.org/review-activation-site",
      default_language: "en",
      distillator_mode: "shadow"
    )
    url = "https://example.org/review-activation-site/event"
    website.webpages.create!(url: url, language: "en", rdf_uri: "rdf:review-activation-site", rdfs_class: rdfs_classes(:one))
    Distillator::FetchCache.create!(
      uri_key: CGI.escape(url),
      normalized_url: url,
      html: "<html>ok</html>",
      body: "<html>ok</html>",
      scrape_date: 1.hour.ago,
      successful_refresh: 1.hour.ago,
      headers: {},
      signals: { "transport_success" => true, "content_success" => true },
      final_url: url
    )
    website.transition_evidences.create!(url: url, check_kind: "statement_delta", status: "checked", statement_count_delta_acceptable: true, checked_at: 1.hour.ago)
    website.transition_evidences.create!(url: url, check_kind: "export_diff", status: "checked", export_diff_checked: true, checked_at: 1.hour.ago)
    website.transition_evidences.create!(
      url: url,
      check_kind: "fetch_parity",
      status: "checked",
      checked_at: 1.hour.ago,
      details: { reason: "review_needed_difference", comparison_policy: "operator", compare_summary: { review_needed_diffs: %w[html_sha256] } }
    )

    publish_transition_fixture(website)

    get website_url(website)

    assert_response :success
    assert_includes @response.body, "Activate after review"
    assert_includes @response.body, "Review before activating"
    assert_not_includes @response.body, "Promote to active"
    assert_not_includes @response.body, "Activate anyway"
  end

  test "website show hides activate anyway when override is not allowed" do
    assert_read_only_page_does_not_fetch
    @website.update!(distillator_mode: "shadow")
    Distillator::TransitionRuntime.stubs(:allow_active_override?).returns(false)

    get website_url(@website)

    assert_response :success
    assert_not_includes @response.body, "Activate anyway"
  end

  test "website show keeps rollout copy compact and destructive actions collapsed" do
    assert_read_only_page_does_not_fetch
    @website.update!(distillator_mode: "legacy")

    get website_url(@website)

    assert_response :success
    assert_operator @response.body.scan("Legacy").length, :>=, 1
    assert_operator @response.body.scan("Wringer remains the production fetch path").length, :<=, 1
    assert_includes @response.body, "Latest transition report"
    assert_includes @response.body, "Refresh upcoming events"
    assert_includes @response.body, "Destroy website"
    assert_not_includes @response.body, "Back"
    assert_select "details.website-danger-zone[open]", 0
    assert_select "details.website-danger-zone summary", text: "Danger zone"
    assert_select "details.website-danger-zone form", 4
  end

  test "should get edit" do
    get edit_website_url(@website)
    assert_response :success
    assert_includes @response.body, 'name="website[distillator_mode]"'
    assert_includes @response.body, ">Legacy<"
    assert_includes @response.body, ">Shadow<"
    assert_includes @response.body, ">Active<"
    assert_includes @response.body, "Use the website Transition card for normal promotion, override, and rollback."
    assert_not_includes @response.body, "Show"
    assert_not_includes @response.body, "Back"
    assert_not_includes @response.body, "new cache"
    assert_not_includes @response.body, ">internal<"
  end

  test "Website editor groups settings with advanced disclosure while keeping all persisted fields editable" do
    get edit_website_url(@website)
    assert_response :success
    assert_select "main#website-settings.website-settings", 1
    assert_select "nav.website-settings__nav[aria-label='Settings sections']", 1
    assert_select "#website-settings-general", 1
    assert_select "#website-settings-operations", 1
    assert_select "#website-resource-list-refresh", 1
    assert_select "details#website-settings-advanced", 1
    assert_select "details#website-settings-advanced[open]", 0
    assert_select "#website-historical-exclusion input[name='website[exclude_past_events]']", 2
    assert_select "input[name='website[auto_pair_events]']", 2
    assert_select "select[name='website[resource_list_language_mode]']", 1
    assert_select "#website-pairing-verification select[name='website[resource_list_pairing_mode]']", 1
    assert_select "#website-pairing-verification select[name='website[pairing_verification_mode]']", 1
    assert_select "details#website-settings-advanced input[name='website[graph_name]']", 1
    assert_select "details#website-settings-advanced select[name='website[distillator_mode]']", 1
    assert_select "details#website-settings-advanced textarea[name='website[resource_list_refresh_plan]']", 1
    assert_select "details#website-settings-advanced select[name='website[fetch_pacing_mode]']", 1
    assert_select ".website-settings__actions input[type=submit][value='Save settings']", 1
  end

  test "should update website" do
    patch website_url(@website), params: { website: { name: @website.name, seedurl: @website.seedurl, distillator_mode: "active" } }
    assert_response :success
    assert_equal "legacy", @website.reload.distillator_mode
  end

  test "activate anyway requires a reason" do
    website = Website.create!(
      name: "Override reason required",
      seedurl: "override-reason-required",
      graph_name: "https://example.org/override-reason-required",
      default_language: "en",
      distillator_mode: "legacy"
    )

    post activate_anyway_website_path(website), params: { reason: "" }

    assert_redirected_to website_url(website)
    assert_equal "legacy", website.reload.distillator_mode
    follow_redirect!
    assert_includes @response.body, "Reason is required for Activate anyway"
  end

  test "activate anyway succeeds in test runtime and records override details" do
    website = Website.create!(
      name: "Override success",
      seedurl: "override-success",
      graph_name: "https://example.org/override-success",
      default_language: "en",
      distillator_mode: "shadow"
    )
    website.transition_evidences.create!(
      url: "https://example.org/override-success",
      check_kind: "fetch_parity",
      status: "pending",
      checked_at: 1.hour.ago
    )

    post activate_anyway_website_path(website), params: { reason: "Manual inspection complete" }

    assert_redirected_to website_url(website)
    assert_equal "active", website.reload.distillator_mode
    event = website.rollout_events.order(:created_at).last
    assert_equal "Manual inspection complete", event.reason
    assert_equal true, event.readiness_snapshot["override"]
    assert_equal "rollout.override", event.readiness_snapshot["event"]
    assert event.readiness_snapshot["blockers"].is_a?(Array)
    assert event.readiness_snapshot["warnings"].is_a?(Array)
  end

  test "activate after review requires a reason" do
    website = ready_review_activation_website(seedurl: "activate-after-review-required")

    post activate_after_review_website_path(website), params: { reason: "   " }

    assert_redirected_to website_url(website)
    assert_equal "shadow", website.reload.distillator_mode
    follow_redirect!
    assert_includes @response.body, "Reason is required for Activate after review"
  end

  test "activate after review records reason and review snapshot" do
    website = ready_review_activation_website(seedurl: "activate-after-review-success")

    post activate_after_review_website_path(website), params: { reason: "Title/date/location match after manual review" }

    assert_redirected_to website_url(website)
    assert_equal "active", website.reload.distillator_mode
    event = website.rollout_events.order(:created_at).last
    assert_equal "Title/date/location match after manual review", event.reason
    assert_equal "rollout.review_activate", event.readiness_snapshot["event"]
    assert_equal true, event.readiness_snapshot["review_activation"]
    assert_equal "review", event.readiness_snapshot["safety"]
    assert_equal "low", event.readiness_snapshot["confidence"]
    assert_equal "operator", event.readiness_snapshot["comparison_policy"]
    assert_equal ["html_sha256"], event.readiness_snapshot["review_needed_fields"]
  end

  test "activate after review rejects legacy body omitted state" do
    website = Website.create!(
      name: "Body omitted review",
      seedurl: "body-omitted-review",
      graph_name: "https://example.org/body-omitted-review",
      default_language: "en",
      distillator_mode: "shadow"
    )
    url = "https://example.org/body-omitted-review/event"
    website.webpages.create!(url: url, language: "en", rdf_uri: "rdf:body-omitted-review", rdfs_class: rdfs_classes(:one))
    Distillator::FetchCache.create!(
      uri_key: CGI.escape(url),
      normalized_url: url,
      html: "<html>ok</html>",
      body: "<html>ok</html>",
      scrape_date: 1.hour.ago,
      successful_refresh: 1.hour.ago,
      headers: {},
      signals: { "transport_success" => true, "content_success" => true },
      final_url: url
    )
    website.transition_evidences.create!(
      url: url,
      check_kind: "fetch_parity",
      status: "checked",
      checked_at: 1.hour.ago,
      details: { reason: "legacy_lookup_body_omitted", comparison_policy: "operator" }
    )
    website.transition_evidences.create!(url: url, check_kind: "statement_delta", status: "checked", statement_count_delta_acceptable: true, checked_at: 1.hour.ago)
    website.transition_evidences.create!(url: url, check_kind: "export_diff", status: "checked", export_diff_checked: true, checked_at: 1.hour.ago)

    post activate_after_review_website_path(website), params: { reason: "Reviewed manually" }

    assert_redirected_to website_url(website)
    assert_equal "shadow", website.reload.distillator_mode
    follow_redirect!
    assert_includes @response.body, "Activate after review is available only for review-needed parity differences."
  end

  test "la vitrine shadow site cannot be promoted to active with missing export evidence" do
    website = Website.create!(
      name: "Hector Charland",
      seedurl: "hector-charland-com",
      graph_name: "https://example.org/hector-charland",
      default_language: "en",
      distillator_mode: "shadow"
    )

    patch website_url(website), params: { website: { distillator_mode: "active" } }

    assert_response :success
    assert_equal "shadow", website.reload.distillator_mode
    assert_includes @response.body, "Cannot activate yet: export check is missing."
  end

  test "la vitrine shadow site can be promoted when durable readiness blockers are empty" do
    website = Website.create!(
      name: "Hector Charland",
      seedurl: "hector-charland-com",
      graph_name: "https://example.org/hector-charland",
      default_language: "en",
      distillator_mode: "shadow"
    )
    url = "https://hector-charland-com.example/event"
    website.webpages.create!(url: url, language: "en", rdf_uri: "rdf:hector-ready", rdfs_class: rdfs_classes(:one))
    Distillator::FetchCache.create!(
      uri_key: CGI.escape(url),
      normalized_url: url,
      html: "<html>ok</html>",
      body: "<html>ok</html>",
      scrape_date: 1.hour.ago,
      successful_refresh: 1.hour.ago,
      headers: {},
      signals: { "transport_success" => true, "content_success" => true },
      final_url: url
    )
    website.transition_evidences.create!(url: url, check_kind: "fetch_parity", status: "checked", details: { representative_urls_checked: true }, checked_at: 1.hour.ago)
    website.transition_evidences.create!(url: url, check_kind: "statement_delta", status: "checked", statement_count_delta_acceptable: true, checked_at: 1.hour.ago)
    website.transition_evidences.create!(url: url, check_kind: "export_diff", status: "checked", export_diff_checked: true, checked_at: 1.hour.ago)

    publish_transition_fixture(website)

    patch website_url(website), params: { website: { distillator_mode: "active" } }

    assert_redirected_to website_url(website)
    assert_equal "active", website.reload.distillator_mode
  end

  test "ordinary shadow site cannot be promoted when checks need review" do
    website = Website.create!(
      name: "Review site",
      seedurl: "review-site",
      graph_name: "https://example.org/review-site",
      default_language: "en",
      distillator_mode: "shadow"
    )
    url = "https://review-site.example/event"
    website.webpages.create!(url: url, language: "en", rdf_uri: "rdf:review-site", rdfs_class: rdfs_classes(:one))
    Distillator::FetchCache.create!(
      uri_key: CGI.escape(url),
      normalized_url: url,
      html: "<html>ok</html>",
      body: "<html>ok</html>",
      scrape_date: 1.hour.ago,
      successful_refresh: 1.hour.ago,
      headers: {},
      signals: { "transport_success" => true, "content_success" => true },
      final_url: url
    )

    patch website_url(website), params: { website: { distillator_mode: "active" } }

    assert_response :success
    assert_equal "shadow", website.reload.distillator_mode
    assert_includes @response.body, "Run a transition check to establish paired extraction evidence."
  end

  test "active to legacy rollback is allowed even when readiness would fail" do
    website = Website.create!(
      name: "Rollback site",
      seedurl: "hector-charland-com",
      graph_name: "https://example.org/rollback",
      default_language: "en",
      distillator_mode: "active"
    )

    patch website_url(website), params: { website: { distillator_mode: "legacy" } }

    assert_redirected_to website_url(website)
    assert_equal "legacy", website.reload.distillator_mode
    assert_equal "rollout.rollback", website.rollout_events.order(:created_at).last.readiness_snapshot["event"]
  end

  test "invalid distillator_mode is rejected" do
    original_mode = @website.distillator_mode

    patch website_url(@website), params: { website: { distillator_mode: "internal" } }

    assert_response :success
    assert_equal original_mode, @website.reload.distillator_mode
    assert_includes @response.body, "Distillator mode is not included in the list"
  end

  test "replay distillator_mode is rejected and preserves prior mode" do
    original_mode = @website.distillator_mode

    patch website_url(@website), params: { website: { distillator_mode: "replay" } }

    assert_response :success
    assert_equal original_mode, @website.reload.distillator_mode
    assert_includes @response.body, "Distillator mode is not included in the list"
  end

  test "blank distillator_mode is rejected and preserves prior mode" do
    @website.update!(distillator_mode: "shadow")

    patch website_url(@website), params: { website: { distillator_mode: "" } }

    assert_response :success
    assert_equal "shadow", @website.reload.distillator_mode
    assert_includes @response.body, "Distillator mode is not included in the list"
  end

  test "random distillator_mode is rejected and preserves prior mode" do
    @website.update!(distillator_mode: "active")

    patch website_url(@website), params: { website: { distillator_mode: "banana" } }

    assert_response :success
    assert_equal "active", @website.reload.distillator_mode
    assert_includes @response.body, "Distillator mode is not included in the list"
  end

  test "should destroy website" do
    assert_difference('Website.count', -1) do
      delete website_url(@website)
    end

    assert_redirected_to websites_url
  end

  test "index sorts by selected column and direction" do
    Website.create!(
      name: "sort-target-b",
      seedurl: "sort-target-b",
      graph_name: "http://example.com/b",
      default_language: "en"
    )
    Website.create!(
      name: "sort-target-a",
      seedurl: "sort-target-a",
      graph_name: "http://example.com/a",
      default_language: "en"
    )

    get websites_url, params: { q: "sort-target", sort: "name", direction: "asc" }
    assert_response :success
    body = @response.body
    assert_operator body.index("sort-target-a"), :<, body.index("sort-target-b")

    get websites_url, params: { q: "sort-target", sort: "name", direction: "desc" }
    assert_response :success
    body = @response.body
    assert_operator body.index("sort-target-b"), :<, body.index("sort-target-a")
  end

  test "index preserves q in sortable links and toggles direction" do
    get websites_url, params: { q: "sort-target", sort: "name", direction: "asc" }
    assert_response :success
    assert_includes @response.body, "q=sort-target"
    assert_includes @response.body, "sort=name"
    assert_includes @response.body, "direction=desc"
  end

  test "index shows direction indicator on active sort column" do
    get websites_url, params: { sort: "name", direction: "asc" }
    assert_response :success
    assert_includes @response.body, "Website ↑"

    get websites_url, params: { sort: "name", direction: "desc" }
    assert_response :success
    assert_includes @response.body, "Website ↓"
  end

  test "index falls back to safe defaults for invalid sort parameters" do
    Website.create!(
      name: "sort-safe-a",
      seedurl: "sort-safe-a",
      graph_name: "http://example.com/safe-a",
      default_language: "en"
    )
    Website.create!(
      name: "sort-safe-b",
      seedurl: "sort-safe-b",
      graph_name: "http://example.com/safe-b",
      default_language: "en"
    )

    get websites_url, params: { q: "sort-safe", sort: "name;DROP TABLE websites", direction: "sideways" }
    assert_response :success
    body = @response.body
    assert_operator body.index("sort-safe-a"), :<, body.index("sort-safe-b")
  end

  test "index sorts computed webpages_count numerically and treats missing values as zero" do
    zero = Website.create!(
      name: "computed webpages zero",
      seedurl: "computed-webpages-zero",
      graph_name: "http://example.com/computed-webpages-zero",
      default_language: "en"
    )
    two = Website.create!(
      name: "computed webpages two",
      seedurl: "computed-webpages-two",
      graph_name: "http://example.com/computed-webpages-two",
      default_language: "en"
    )
    ten = Website.create!(
      name: "computed webpages ten",
      seedurl: "computed-webpages-ten",
      graph_name: "http://example.com/computed-webpages-ten",
      default_language: "en"
    )

    2.times do |index|
      Webpage.create!(
        url: "http://example.com/computed-two/#{index}",
        language: "en",
        rdf_uri: "computed-two-#{two.id}-#{index}",
        rdfs_class: rdfs_classes(:one),
        website: two
      )
    end

    10.times do |index|
      Webpage.create!(
        url: "http://example.com/computed-ten/#{index}",
        language: "en",
        rdf_uri: "computed-ten-#{ten.id}-#{index}",
        rdfs_class: rdfs_classes(:one),
        website: ten
      )
    end

    get websites_url, params: { q: "computed webpages", sort: "webpages_count", direction: "asc" }
    assert_response :success
    body = @response.body
    assert_operator body.index(zero.name), :<, body.index(two.name)
    assert_operator body.index(two.name), :<, body.index(ten.name)

    get websites_url, params: { q: "computed webpages", sort: "webpages_count", direction: "desc" }
    assert_response :success
    body = @response.body
    assert_operator body.index(ten.name), :<, body.index(two.name)
    assert_operator body.index(two.name), :<, body.index(zero.name)
  end

  test "index filters by seedurl partial match" do
    Website.create!(
      name: "seed filter one",
      seedurl: "seed-match",
      graph_name: "http://example.com/seed-one",
      default_language: "en"
    )
    Website.create!(
      name: "seed filter two",
      seedurl: "other-seed-two",
      graph_name: "http://example.com/seed-two",
      default_language: "en"
    )

    get websites_url, params: { seed_filter: "seed-match" }
    assert_response :success
    assert_includes @response.body, "seed-match"
    assert_not_includes @response.body, "other-seed-two"
  end

  test "index filters by q case-insensitively" do
    Website.create!(
      name: "Culture Alpha",
      seedurl: "culture-alpha",
      graph_name: "http://example.com/culture-alpha",
      default_language: "en"
    )
    Website.create!(
      name: "culture Beta",
      seedurl: "culture-beta",
      graph_name: "http://example.com/culture-beta",
      default_language: "en"
    )

    get websites_url, params: { q: "cultu" }
    assert_response :success
    assert_includes @response.body, "Culture Alpha"
    assert_includes @response.body, "culture Beta"
  end

  test "index filters by default_language exact match" do
    Website.create!(
      name: "lang filter en",
      seedurl: "lang-filter-en",
      graph_name: "http://example.com/lang-en",
      default_language: "en"
    )
    Website.create!(
      name: "lang filter fr",
      seedurl: "lang-filter-fr",
      graph_name: "http://example.com/lang-fr",
      default_language: "fr"
    )

    get websites_url, params: { default_language: "fr" }
    assert_response :success
    assert_includes @response.body, "lang-filter-fr"
    assert_not_includes @response.body, "lang-filter-en"
  end

  test "websites index filters by legacy distillator mode" do
    legacy = Website.create!(
      name: "legacy rollout site",
      seedurl: "legacy-rollout-site",
      graph_name: "http://example.com/legacy-rollout-site",
      default_language: "en",
      distillator_mode: "legacy"
    )
    shadow = Website.create!(
      name: "shadow rollout site",
      seedurl: "shadow-rollout-site",
      graph_name: "http://example.com/shadow-rollout-site",
      default_language: "en",
      distillator_mode: "shadow"
    )

    get websites_url, params: { distillator_mode: "legacy" }

    assert_response :success
    assert_includes @response.body, legacy.name
    assert_not_includes @response.body, shadow.name
  end

  test "websites index filters by shadow distillator mode" do
    legacy = Website.create!(
      name: "legacy rollout site",
      seedurl: "legacy-rollout-site",
      graph_name: "http://example.com/legacy-rollout-site",
      default_language: "en",
      distillator_mode: "legacy"
    )
    shadow = Website.create!(
      name: "shadow rollout site",
      seedurl: "shadow-rollout-site",
      graph_name: "http://example.com/shadow-rollout-site",
      default_language: "en",
      distillator_mode: "shadow"
    )

    get websites_url, params: { distillator_mode: "shadow" }

    assert_response :success
    assert_includes @response.body, shadow.name
    assert_not_includes @response.body, legacy.name
    assert_includes @response.body, 'name="distillator_mode"'
  end

  test "websites index filters by active distillator mode" do
    active = Website.create!(
      name: "active rollout site",
      seedurl: "active-rollout-site",
      graph_name: "http://example.com/active-rollout-site",
      default_language: "en",
      distillator_mode: "active"
    )
    legacy = Website.create!(
      name: "legacy rollout site two",
      seedurl: "legacy-rollout-site-two",
      graph_name: "http://example.com/legacy-rollout-site-two",
      default_language: "en",
      distillator_mode: "legacy"
    )

    get websites_url, params: { distillator_mode: "active" }

    assert_response :success
    assert_includes @response.body, active.name
    assert_not_includes @response.body, legacy.name
  end

  test "websites index ignores invalid distillator mode safely" do
    safe = Website.create!(
      name: "safe rollout site",
      seedurl: "safe-rollout-site",
      graph_name: "http://example.com/safe-rollout-site",
      default_language: "en",
      distillator_mode: "legacy"
    )

    get websites_url, params: { distillator_mode: "shadow;DROP TABLE websites" }

    assert_response :redirect
    assert_redirected_to "/websites"
    follow_redirect!
    assert_response :success
    assert_includes @response.body, safe.name
  end

  test "websites index filters by unknown unset distillator mode" do
    Website.create!(
      name: "unknown rollout blank",
      seedurl: "unknown-rollout-blank",
      graph_name: "http://example.com/unknown-rollout-blank",
      default_language: "en",
      distillator_mode: "legacy"
    ).update_column(:distillator_mode, "")
    Website.create!(
      name: "known rollout active",
      seedurl: "known-rollout-active",
      graph_name: "http://example.com/known-rollout-active",
      default_language: "en",
      distillator_mode: "active"
    )

    get websites_url, params: { distillator_mode: "unknown" }

    assert_response :success
    assert_includes @response.body, "unknown rollout blank"
    assert_not_includes @response.body, "known rollout active"
  end

  test "websites index shows staging warning and invalid on staging summary link" do
    ENV["DISTILLATOR_RUNTIME"] = "staging"
    @website.update!(distillator_mode: "legacy")

    get websites_url

    assert_response :success
    assert_includes @response.body, "Staging requires every website to be Shadow or Active."
    assert_select 'a[href="/websites?distillator_mode=invalid_on_staging"]', text: /Invalid on staging:/
  ensure
    ENV["DISTILLATOR_RUNTIME"] = nil
  end

  test "websites index filters invalid on staging rows" do
    ENV["DISTILLATOR_RUNTIME"] = "staging"
    Website.create!(
      name: "Legacy invalid website filter",
      seedurl: "legacy-invalid-website-filter",
      graph_name: "http://example.com/legacy-invalid-website-filter",
      default_language: "en",
      distillator_mode: "legacy"
    )
    Website.create!(
      name: "Active valid website filter",
      seedurl: "active-valid-website-filter",
      graph_name: "http://example.com/active-valid-website-filter",
      default_language: "en",
      distillator_mode: "active"
    )

    get websites_url, params: { distillator_mode: "invalid_on_staging" }

    assert_response :success
    assert_includes @response.body, "Legacy invalid website filter"
    assert_not_includes @response.body, "Active valid website filter"
  ensure
    ENV["DISTILLATOR_RUNTIME"] = nil
  end

  test "index filters by graph_name partial match" do
    Website.create!(
      name: "graph filter one",
      seedurl: "graph-filter-one",
      graph_name: "http://example.com/graph-match",
      default_language: "en"
    )
    Website.create!(
      name: "graph filter two",
      seedurl: "graph-filter-two",
      graph_name: "http://example.com/graph-other",
      default_language: "en"
    )

    get websites_url, params: { graph_name: "graph-match" }
    assert_response :success
    assert_includes @response.body, "graph-filter-one"
    assert_not_includes @response.body, "graph-filter-two"
  end

  test "index composes filtering with sorting" do
    Website.create!(
      name: "compose sort b",
      seedurl: "compose-seed-b",
      graph_name: "http://example.com/compose-b",
      default_language: "en"
    )
    Website.create!(
      name: "compose sort a",
      seedurl: "compose-seed-a",
      graph_name: "http://example.com/compose-a",
      default_language: "en"
    )
    Website.create!(
      name: "compose sort outside",
      seedurl: "outside-seed",
      graph_name: "http://example.com/compose-outside",
      default_language: "en"
    )

    get websites_url, params: { seed_filter: "compose-seed", sort: "name", direction: "asc" }
    assert_response :success
    body = @response.body
    assert_operator body.index("compose sort a"), :<, body.index("compose sort b")
    assert_not_includes body, "compose sort outside"
  end

  test "websites index preserves distillator mode filter in sort links" do
    get websites_url, params: { distillator_mode: "shadow", q: "sort-target", sort: "name", direction: "asc" }

    assert_response :success
    assert_sort_link_preserves_params(
      label: "Website",
      sort_key: "name",
      params: { distillator_mode: "shadow", q: "sort-target" }
    )
  end

  test "websites index reset filters clears distillator mode" do
    get websites_url, params: { distillator_mode: "shadow", q: "needle" }

    assert_response :success
    assert_harmonized_reset_filters_link(path: "/websites")
    assert_select 'a[href="/websites"]', text: "Reset filters"
  end

  test "index handles empty or invalid filter params without breaking" do
    get websites_url, params: { q: "", seed_filter: "", default_language: "xx", graph_name: "" }
    assert_response :success
  end

  test "index with blank filters shows unfiltered results" do
    Website.create!(
      name: "blank-filter-one",
      seedurl: "blank-filter-seed-1",
      graph_name: "http://example.com/blank-one",
      default_language: "en"
    )
    Website.create!(
      name: "blank-filter-two",
      seedurl: "blank-filter-seed-2",
      graph_name: "http://example.com/blank-two",
      default_language: "fr"
    )

    get websites_url, params: { q: "", seed_filter: "", default_language: "", graph_name: "" }
    assert_response :success
    assert_includes @response.body, "blank-filter-one"
    assert_includes @response.body, "blank-filter-two"
  end

  test "index treats wildcard as a literal filter value" do
    get websites_url, params: { q: "*", seed_filter: "*", graph_name: "*" }
    assert_response :success
    assert_not_includes @response.body, websites(:one).name
    assert_not_includes @response.body, websites(:two).name
  end

  test "websites index renders active cache link in legacy and internal modes" do
    assert_read_only_page_does_not_fetch

    ENV["DISTILLATOR_FETCH_MODE"] = "legacy"
    get websites_url
    assert_response :success
    assert_includes @response.body, "Open active cache"

    ENV["DISTILLATOR_FETCH_MODE"] = "internal"
    get websites_url
    assert_response :success
    assert_includes @response.body, "Open active cache"
  end

  test "websites index renders rollout badge for legacy website" do
    assert_read_only_page_does_not_fetch
    @website.update!(distillator_mode: "legacy")

    get websites_url

    assert_response :success
    assert_includes @response.body, "Legacy"
    assert_not_includes @response.body, ">legacy<"
  end

  test "websites index renders rollout badge for shadow website" do
    assert_read_only_page_does_not_fetch
    @website.update!(distillator_mode: "shadow")

    get websites_url

    assert_response :success
    assert_includes @response.body, "Shadow"
    assert_not_includes @response.body, ">shadow<"
  end

  test "websites index renders rollout badge for active website" do
    assert_read_only_page_does_not_fetch
    @website.update!(distillator_mode: "active")

    get websites_url

    assert_response :success
    assert_includes @response.body, "Active"
    assert_not_includes @response.body, ">active<"
  end

  test "websites index renders safe fallback for unknown rollout mode" do
    assert_read_only_page_does_not_fetch
    @website.update_column(:distillator_mode, "")

    get websites_url

    assert_response :success
    assert_includes @response.body, "Unknown"
  end

  test "websites index rollout badges do not expose internal mode names" do
    assert_read_only_page_does_not_fetch
    @website.update!(distillator_mode: "active")

    get websites_url

    assert_response :success
    assert_not_includes @response.body, ">internal<"
  end

  test "website detail shows rollout panel for legacy website" do
    assert_read_only_page_does_not_fetch
    @website.update!(distillator_mode: "legacy")

    get website_url(@website)

    assert_response :success
    assert_includes @response.body, "Transition verdict"
    assert_includes @response.body, "Not checked: Run a transition check to establish paired extraction evidence."
    assert_includes @response.body, "Statements missing | Export missing | Fetch missing"
    assert_includes @response.body, "Move to shadow"
    assert_includes @response.body, "Blocking reason / promote control"
    assert_not_includes @response.body, "Queue transition check"
  end

  test "website detail shows rollout panel for shadow website" do
    assert_read_only_page_does_not_fetch
    stub_remote_wringer_endpoint
    website = ready_shadow_website(seedurl: "rollout-panel-shadow")

    get website_url(website)

    assert_response :success
    assert_includes @response.body, "Transition verdict"
    assert_includes @response.body, "Ready: all transition checks passed."
    assert_includes @response.body, "Statements passed | Export passed | Fetch passed"
    assert_includes @response.body, "Promote to active"
    assert_includes @response.body, "Run transition batch check"
  end

  test "website detail shows rollout panel for active website" do
    assert_read_only_page_does_not_fetch
    @website.update!(distillator_mode: "active")

    get website_url(@website)

    assert_response :success
    assert_includes @response.body, "Latest comparison"
    assert_includes @response.body, "Rollback to Legacy Wringer"
  end

  test "website detail shows comparison link only for shadow website" do
    assert_read_only_page_does_not_fetch
    stub_remote_wringer_endpoint
    @website.update!(distillator_mode: "shadow")

    get website_url(@website)

    assert_response :success
    assert_not_includes @response.body, "Compare Condenser vs Wringer"
  end

  test "website detail shows legacy inspection link for active website" do
    assert_read_only_page_does_not_fetch
    stub_remote_wringer_endpoint
    @website.update!(distillator_mode: "active")

    get website_url(@website)

    assert_response :success
    assert_includes @response.body, "Open cache diagnostics"
    assert_not_includes @response.body, "Inspect legacy Wringer"
  end

  test "website detail rollout panel does not fetch" do
    assert_read_only_page_does_not_fetch
    @website.update!(distillator_mode: "shadow")

    get website_url(@website)

    assert_response :success
  end

  test "website rollout panel uses centralized operator copy and avoids retired wording" do
    assert_read_only_page_does_not_fetch
    @website.update!(distillator_mode: "active")

    get website_url(@website)

    assert_response :success
    assert_includes @response.body, "Transition"
    assert_includes @response.body, Distillator::RolloutCopy.label(:active)
    assert_not_includes @response.body, Distillator::RolloutCopy.rollout_panel_title
    assert_not_includes @response.body, "Distillator rollout"
    assert_not_includes @response.body, "internal"
    assert_not_includes @response.body, "new cache"
    assert_not_includes @response.body, "phase I"
    assert_not_includes @response.body, "preview only"
    assert_not_includes @response.body, "first UI batch"
  end

  test "websites index shows rollout summary counts" do
    Website.create!(
      name: "summary shadow",
      seedurl: "summary-shadow",
      graph_name: "http://example.com/summary-shadow",
      default_language: "en",
      distillator_mode: "shadow"
    )

    get websites_url

    assert_response :success
    assert_includes @response.body, "Legacy:"
    assert_includes @response.body, "Shadow:"
    assert_includes @response.body, "Active:"
    assert_select '.website-rollout-summary a', text: /Unknown:/, count: 0
  end

  test "websites index summary counts include legacy shadow active and unknown" do
    Website.create!(
      name: "summary legacy",
      seedurl: "summary-legacy",
      graph_name: "http://example.com/summary-legacy",
      default_language: "en",
      distillator_mode: "legacy"
    )
    Website.create!(
      name: "summary active",
      seedurl: "summary-active",
      graph_name: "http://example.com/summary-active",
      default_language: "en",
      distillator_mode: "active"
    )
    Website.create!(
      name: "summary unknown",
      seedurl: "summary-unknown",
      graph_name: "http://example.com/summary-unknown",
      default_language: "en",
      distillator_mode: "legacy"
    ).update_column(:distillator_mode, "")

    get websites_url

    assert_response :success
    assert_select 'a[href="/websites?distillator_mode=legacy"]', text: /Legacy:/
    assert_select 'a[href="/websites?distillator_mode=shadow"]', text: /Shadow:/
    assert_select 'a[href="/websites?distillator_mode=active"]', text: /Active:/
    assert_select 'a[href="/websites?distillator_mode=unknown"]', text: /Unknown:/
  end

  test "websites index summary counts remain global when search is applied" do
    Website.create!(
      name: "global legacy count",
      seedurl: "global-legacy-count",
      graph_name: "http://example.com/global-legacy-count",
      default_language: "en",
      distillator_mode: "legacy"
    )
    Website.create!(
      name: "global shadow count",
      seedurl: "global-shadow-count",
      graph_name: "http://example.com/global-shadow-count",
      default_language: "en",
      distillator_mode: "shadow"
    )

    get websites_url, params: { q: "global legacy count" }

    assert_response :success
    assert_includes @response.body, "Shadow: 1"
  end

  test "websites index does not fetch" do
    assert_read_only_page_does_not_fetch

    get websites_url

    assert_response :success
  end

  test "website edit does not fetch" do
    assert_read_only_page_does_not_fetch

    get edit_website_url(@website)

    assert_response :success
  end

  test "website new does not fetch" do
    assert_read_only_page_does_not_fetch

    get new_website_url

    assert_response :success
  end

  test "active website distinguishes reviewed activation from the historical warnings and current observations" do
    assert_read_only_page_does_not_fetch
    Distillator::TransitionCheckRunner.expects(:call).never
    Distillator::RefreshRunner.expects(:call).never
    ExportArtsdataService.expects(:call).never
    website = ready_review_activation_website(seedurl: "active-reviewed-page")
    result = Distillator::RolloutTransition.call(website: website, to_mode: "active", review: true, reason: "Reviewed live event titles")
    assert result.success?, result.errors.inspect
    snapshot = website.rollout_events.last.readiness_snapshot.deep_dup

    get website_url(website)

    assert_response :success
    assert_select '#active-operation h2', text: "Active on Condenser"
    assert_select '#active-operation', text: /Activated after review.*Reviewed live event titles/m
    assert_select '#website-transition h2', text: "Latest comparison"
    assert_select "#active-operation #website-confirm-migrate", count: 0
    assert_no_difference "Distillator::RolloutEvent.count" do
      post confirm_cutover_website_path(website), params: { completed_at: Time.current.iso8601, operator: "Operator", evidence: "Import report" }
    end
    assert_response :see_other
    assert_equal "A passing Thorough check is required before you can confirm migration.", flash[:alert]
    assert_equal snapshot, website.rollout_events.last.readiness_snapshot
    get website_url(website)
    assert_select '#website-transition strong', text: "Reviewed and accepted for this activation."
    assert_select '#active-operation strong', text: "Awaiting active refresh"
    assert_select 'h2', text: "Blocking reason / promote control", count: 0
    assert_select 'input[value="Promote to active"]', 0
    assert_select 'details.rollout-audit-details:not([open]) summary', text: "Warnings accepted at activation"
    assert_select 'details.rollout-audit-details', text: /Warnings at that time:.*Condenser and Wringer differ/m
    assert_select 'a', text: "Refresh upcoming events", count: 1
    assert_select 'a[href*="publishable=true"][href*="scope=all"]', text: /all dates/
    assert_select 'a[href*="archive_state=active"][href*="rdfs_class=Event"]', text: /Upcoming event pages/
    assert_select 'a[href*="selected=true"][href*="term=xpath"][href*="per_page=100"]', text: "Selected XPath sources"
    assert_select 'nav[aria-label="Current website"] a[href*="selected=true"][href*="term=xpath"][href*="per_page=100"]', text: "Sources"

    cache = Distillator::FetchCache.find(Distillator::ShadowReportQuery.latest_cache_for_website(website).id)
    cache.update!(scrape_date: 1.minute.from_now, health_status: "network_failed", signals: { transport_success: false, fetch_backend: "native" })
    get website_url(website)
    assert_response :success
    assert_select '#active-operation .cache-page-notice', text: "Latest observed fetch failed"
    assert_select '#active-operation', text: /Backend: native/
    assert_select '#website-transition strong', text: "Reviewed and accepted for this activation."
    assert_equal snapshot, website.rollout_events.last.readiness_snapshot

    website.transition_runs.create!(status: "failed", requested_at: Time.current, completed_at: Time.current,
      configuration_digest: website.latest_completed_transition_run.configuration_digest, error_message: "New comparison failed")
    get website_url(website)
    assert_response :success
    assert_select '#website-transition strong', text: "Reviewed and accepted for this activation."
    assert_select '#website-batch-jobs-transition', text: /New comparison failed/
  end

  test "website offers event quantity and field strictness beside the batch check and restores the requested scope" do
    get website_url(@website)
    assert_response :success
    assert_select '#website-batch-jobs-transition select[name="check_options[sample_mode]"] option[value="all"]'
    assert_select '#website-batch-jobs-transition select[name="check_options[strictness]"] option[value="strict"]'
    assert_select '#website-batch-jobs-transition input[type=number][name="check_options[sample_size]"][max="1000"]'
    run = Distillator::TransitionRun.request!(website: @website, options: { sample_mode: "all", strictness: "strict" }).run
    get website_url(@website)
    assert_response :success
    assert_select '#website-batch-jobs-transition fieldset[disabled]'
    assert_select '#website-batch-jobs-transition option[value="all"][selected]'
    assert_select '#website-batch-jobs-transition option[value="strict"][selected]'
    assert_equal run.id, @website.latest_transition_run.id
    assert_select 'a[href="' + distillator_transition_check_path(run) + '"]', text: "View run ##{run.id} status"
  end

  test "emergency activation is collapsed and separate from normal controls while a check is queued" do
    Distillator::TransitionRuntime.stubs(:allow_active_override?).returns(true)
    @website.update!(distillator_mode: "legacy")
    Distillator::TransitionRun.request!(website: @website)
    get website_url(@website)
    assert_response :success
    assert_select '#website-emergency-override:not([open])' do
      assert_select 'summary', text: "Emergency activation override"
      assert_select 'input[type=submit][value="Activate anyway"]'
    end
    assert_select '#website-batch-jobs-transition input[value="Activate anyway"]', count: 0
    assert_select '.website-transition-check-form input[value="Activate anyway"]', count: 0
  end

  private

  def ready_shadow_website(seedurl:)
    website = Website.create!(
      name: "Ready shadow #{seedurl}",
      seedurl: seedurl,
      graph_name: "https://example.org/#{seedurl}",
      default_language: "en",
      distillator_mode: "shadow"
    )
    url = "https://example.org/#{seedurl}/event"
    website.webpages.create!(url: url, language: "en", rdf_uri: "rdf:#{seedurl}", rdfs_class: rdfs_classes(:one))
    Distillator::FetchCache.create!(
      uri_key: CGI.escape(url),
      normalized_url: url,
      html: "<html>ok</html>",
      body: "<html>ok</html>",
      scrape_date: 1.hour.ago,
      successful_refresh: 1.hour.ago,
      headers: {},
      signals: { "transport_success" => true, "content_success" => true },
      final_url: url
    )
    website.transition_evidences.create!(url: url, check_kind: "fetch_parity", status: "checked", details: { representative_urls_checked: true }, checked_at: 1.hour.ago)
    website.transition_evidences.create!(url: url, check_kind: "statement_delta", status: "checked", statement_count_delta_acceptable: true, checked_at: 1.hour.ago)
    website.transition_evidences.create!(url: url, check_kind: "export_diff", status: "checked", export_diff_checked: true, checked_at: 1.hour.ago)
    publish_transition_fixture(website)
    website
  end

  def blocked_shadow_website(seedurl:)
    website = Website.create!(
      name: "Blocked shadow #{seedurl}",
      seedurl: seedurl,
      graph_name: "https://example.org/#{seedurl}",
      default_language: "en",
      distillator_mode: "shadow"
    )
    url = "https://example.org/#{seedurl}/event"
    website.webpages.create!(url: url, language: "en", rdf_uri: "rdf:#{seedurl}", rdfs_class: rdfs_classes(:one))
    Distillator::FetchCache.create!(
      uri_key: CGI.escape(url),
      normalized_url: url,
      html: "<html>ok</html>",
      body: "<html>ok</html>",
      scrape_date: 1.hour.ago,
      successful_refresh: 1.hour.ago,
      headers: {},
      signals: { "transport_success" => true, "content_success" => true },
      final_url: url
    )
    website.transition_evidences.create!(
      url: url,
      check_kind: "statement_delta",
      status: "failed",
      statement_count_delta_acceptable: false,
      checked_at: 1.hour.ago
    )
    publish_transition_fixture(website)
    website
  end

  def ready_review_activation_website(seedurl:)
    website = Website.create!(
      name: "Review-ready #{seedurl}",
      seedurl: seedurl,
      graph_name: "https://example.org/#{seedurl}",
      default_language: "en",
      distillator_mode: "shadow"
    )
    url = "https://example.org/#{seedurl}/event"
    website.webpages.create!(url: url, language: "en", rdf_uri: "rdf:#{seedurl}", rdfs_class: rdfs_classes(:one))
    Distillator::FetchCache.create!(
      uri_key: CGI.escape(url),
      normalized_url: url,
      html: "<html>ok</html>",
      body: "<html>ok</html>",
      scrape_date: 1.hour.ago,
      successful_refresh: 1.hour.ago,
      headers: {},
      signals: { "transport_success" => true, "content_success" => true },
      final_url: url
    )
    website.transition_evidences.create!(
      url: url,
      check_kind: "fetch_parity",
      status: "checked",
      checked_at: 1.hour.ago,
      details: {
        reason: "review_needed_difference",
        comparison_policy: "operator",
        compare_summary: { review_needed_diffs: ["html_sha256"] }
      }
    )
    website.transition_evidences.create!(url: url, check_kind: "statement_delta", status: "checked", statement_count_delta_acceptable: true, checked_at: 1.hour.ago)
    website.transition_evidences.create!(url: url, check_kind: "export_diff", status: "checked", export_diff_checked: true, checked_at: 1.hour.ago)
    publish_transition_fixture(website)
    website
  end

  def create_publishable_statements_for(webpage)
    [
      [properties(:four), "Publishable title"],
      [properties(:location), '[["Salle","uri:place"]]'],
      [properties(:six), '["2026-06-01T20:00:00-04:00"]']
    ].each do |property, cache|
      source = Source.create!(
        website: webpage.website,
        property: property,
        language: "en",
        selected: true,
        algorithm_value: "controller-test"
      )

      Statement.create!(
        webpage: webpage,
        source: source,
        cache: cache,
        status: "ok",
        selected_individual: true
      )
      Statement.where(webpage: webpage, source: source).update_all(status: "ok")
    end
  end

  def assert_read_only_page_does_not_fetch
    Distillator::FetchCacheStore.expects(:fetch).never
    Distillator::FetchService.expects(:fetch).never
    Distillator::NativeFetch.expects(:call).never
    Distillator::FetchShadowComparator.expects(:call).never
  end

  def assert_no_cohort_source_requests
    WebMock.assert_not_requested(:any, Distillator::Cohorts::LavitrinePipeline.query_url)
  end

  def stub_remote_wringer_endpoint
    Distillator::WringerEndpoint.stubs(:current).returns(
      Distillator::WringerEndpoint::Result.new(
        compatibility_base_url: "http://compat.example",
        legacy_lookup_base_url: "http://wringer.example",
        compatibility_source: "DISTILLATOR_COMPAT_BASE_URL",
        state: :remote_configured,
        status_label: "Current Wringer: Remote configured",
        status_detail: "http://compat.example via DISTILLATOR_COMPAT_BASE_URL"
      )
    )
  end
end
