require 'test_helper'

class WebpagesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @webpage = webpages(:one)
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

  def create_test_website_with_webpage(distillator_mode:, seedurl:, url:)
    website = Website.create!(
      name: "cache link #{seedurl}",
      seedurl: seedurl,
      graph_name: "http://example.com/#{seedurl}",
      default_language: "en",
      distillator_mode: distillator_mode
    )

    webpage = Webpage.create!(
      url: url,
      language: "en",
      rdf_uri: "rdf:#{seedurl}",
      rdfs_class: rdfs_classes(:one),
      website: website,
      archive_date: Time.zone.parse("2026-01-01 12:00:00")
    )

    [website, webpage]
  end

  def build_transition_inspection_website(seedurl: "transition-inspection-site")
    website = Website.create!(
      name: "Transition inspection #{seedurl}",
      seedurl: seedurl,
      graph_name: "http://example.com/#{seedurl}",
      default_language: "en"
    )

    active_publishable = Webpage.create!(
      url: "https://example.org/#{seedurl}/active-publishable",
      language: "en",
      rdf_uri: "rdf:#{seedurl}:active-publishable",
      rdfs_class: rdfs_classes(:one),
      website: website,
      archive_date: 3.days.from_now
    )
    create_publishable_statements_for(active_publishable)

    archived_publishable = Webpage.create!(
      url: "https://example.org/#{seedurl}/archived-publishable",
      language: "en",
      rdf_uri: "rdf:#{seedurl}:archived-publishable",
      rdfs_class: rdfs_classes(:one),
      website: website,
      archive_date: 2.days.ago
    )
    create_publishable_statements_for(archived_publishable)

    active_unpublishable = Webpage.create!(
      url: "https://example.org/#{seedurl}/active-unpublishable",
      language: "en",
      rdf_uri: "rdf:#{seedurl}:active-unpublishable",
      rdfs_class: rdfs_classes(:one),
      website: website,
      archive_date: 5.days.from_now
    )

    place_page = Webpage.create!(
      url: "https://example.org/#{seedurl}/place-page",
      language: "en",
      rdf_uri: "rdf:#{seedurl}:place-page",
      rdfs_class: rdfs_classes(:place),
      website: website,
      archive_date: 5.days.from_now
    )

    [website, active_publishable, archived_publishable, active_unpublishable, place_page]
  end

  test "archive-only Webpages shortcut retains records instead of deleting them" do
    website = Website.create!(name: "Archived UI site", seedurl: "archived-ui-site",
      graph_name: "https://example.org/archived-ui-site", default_language: "en")
    archived = Webpage.create!(website: website, url: "https://example.org/archived-ui/old",
      rdf_uri: "footlight:archived-ui-old", language: "en", rdfs_class: rdfs_classes(:one),
      archive_date: 3.days.ago)
    other = Webpage.create!(website: website, url: "https://example.org/archived-ui/place",
      rdf_uri: "footlight:archived-ui-place", language: "en", rdfs_class: rdfs_classes(:place),
      archive_date: 3.days.ago)

    get webpages_url, params: { seedurl: website.seedurl, scope: "all" }
    assert_response :success
    assert_select ".webpages-table a[href=?]", archived.url, count: 0
    assert_select ".webpages-table a[href=?]", other.url, minimum: 1
    assert_select "a[href=?]", webpages_path(seedurl: website.seedurl, scope: "all", event_state: "archived"),
      text: "View archived Event Webpages", count: 1
    assert_select "form[action*='delete_archived_event_webpages']", count: 0

    get webpages_url, params: { seedurl: website.seedurl, scope: "all", event_state: "archived" }
    assert_response :success
    assert_select "a[href=?]", archived.url, text: "Preview", count: 1
    assert_select "a[href='http://kg.footlight.io/resource/archived-ui-old']", text: "Resource", count: 1
    assert_select ".webpages-table a[href=?]", other.url, count: 0
    assert_select "a", text: "Back to current Webpages", count: 1
    assert Webpage.exists?(archived.id)
    assert Webpage.exists?(other.id)
  end

  test "archived Webpages are reachable by the explicit site-wide shortcut" do
    website = Website.create!(name: "Archived website", seedurl: "archived-website",
      graph_name: "https://example.org/archived-website", default_language: "en")
    old_page = Webpage.create!(website: website, url: "https://example.org/archived-site/old",
      rdf_uri: "footlight:archived-site-old", language: "en", rdfs_class: rdfs_classes(:one),
      archive_date: 2.days.ago)

    get webpages_url, params: { seedurl: website.seedurl, event_state: "archived" }
    follow_redirect! if response.redirect?
    assert_response :success
    assert_select ".webpages-table a[href=?]", old_page.url, minimum: 1
    assert Webpage.exists?(old_page.id)
  end

  test "Webpages Preview never links directly to RDF endpoints" do
    website = Website.create!(name: "Preview RDF handling", seedurl: "preview-rdf-handling",
      graph_name: "https://example.org/preview-rdf-handling", default_language: "en")
    rdf = Webpage.create!(website: website, url: "http://kg.footlight.io/resource/preview-rdf",
      rdf_uri: "footlight:preview-rdf", language: "en", rdfs_class: rdfs_classes(:one))

    get webpages_url, params: { seedurl: website.seedurl, scope: "all" }
    assert_response :success
    assert_select ".webpages-table a[href=?]", rdf.url, text: "Preview", count: 0
    assert_select ".webpages-table a[href=?]", rdf.url, text: "Resource", count: 1

    publisher = Webpage.create!(website: website, url: "https://placedesarts.com/en/preview-rdf",
      rdf_uri: rdf.rdf_uri, language: "en", rdfs_class: rdfs_classes(:one))
    get webpages_url, params: { seedurl: website.seedurl, scope: "all" }
    assert_response :success
    assert_select ".webpages-table a[href=?][target='_blank']", publisher.url, text: "Preview", count: 2
    assert_select ".webpages-table a[data-source-page-view]", count: 0
  end

  test "virtual Event rows show generation evidence and collection refresh replaces independent fetching" do
    site = Website.create!(name: "Virtual UI test", seedurl: "virtual-ui-test",
      graph_name: "https://example.org/virtual-ui", default_language: "en")
    root = site.webpages.create!(url: "https://example.org/virtual-ui/calendar.json", language: "en",
      rdf_uri: "footlight:virtual-ui-root", rdfs_class: RdfsClass.find_or_create_by!(name: "ResourceList"))
    collection = Distillator::VirtualDocumentCollection.create!(website: site, resource_list: root,
      source_url: root.url, scheduled_single_array: true)
    event = site.webpages.create!(url: Distillator::VirtualDocumentInput.url_for(collection, 1), language: "en",
      rdf_uri: "footlight:virtual-ui-1", rdfs_class: RdfsClass.find_or_create_by!(name: "Event"))
    Distillator::VirtualDocumentStore.activate!(collection: collection, snapshot_json: '[{"id":1}]',
      verified_at: Time.current, complete: true, attempt_key: "ui", projection_revision: "identity-v1")
    Distillator::FetchService.expects(:fetch_result).never

    get webpages_url, params: { seedurl: site.seedurl, scope: "all" }
    assert_response :success
    assert_select "[data-virtual-document-state='fresh']", text: /Document verified/
    assert_select ".webpages-table a[href=?]", webpage_path(root), text: "JSON collection", count: 1
    assert_select ".webpages-table a[href=?]", event.url, text: "Preview", count: 0
    get webpage_url(event)
    assert_response :success
    assert_select "dt", text: "Document content last changed"
    assert_select "form[action=?]", refetch_source_webpage_path(event), count: 0
    assert_select "form[action=?]", refresh_statements_webpage_path(event), count: 0

    post refetch_source_webpage_path(event)
    assert_response :see_other
    assert_match(/no independent source fetch/, flash[:alert])
    post refresh_statements_webpage_path(event)
    assert_response :see_other
    assert_match(/instead of an individual virtual document/, flash[:alert])
    get webpage_url(root)
    assert_response :success
    assert_select "form[action=?]", refresh_statements_webpage_path(root), count: 1
    assert_select "form[action=?]", refetch_source_webpage_path(root), count: 0
    post refetch_source_webpage_path(root)
    assert_response :see_other
    assert_match(/no independent source fetch/, flash[:alert])
    post reconcile_urls_webpage_path(root)
    assert_response :see_other
    assert_match(/verified together/, flash[:alert])
    RefreshWebpageJob.expects(:perform_later).with(root.id, "resource_list").returns(stub)
    post refresh_statements_webpage_path(root)
    assert_response :see_other
    assert_match(/JSON collection refresh queued/, flash[:notice])
  end

  test "webpages json index preserves existing contract" do
    website, publishable_page, = build_transition_inspection_website

    get webpages_url(format: :json), params: { seedurl: website.seedurl }

    assert_response :success
    payload = JSON.parse(response.body)
    assert_equal 1, payload.size
    assert_equal publishable_page.url, payload.first["url"]
    assert_includes payload.first.keys, "rdf_uri"
    assert_includes payload.first.keys, "publishable"
  end

  test "webpages index renders harmonized table shell and filters" do
    get webpages_url

    assert_response :success
    assert_harmonized_table_shell
    assert_select ".harmonized-table-filters", 1
    assert_harmonized_filter_form(action: "/webpages")
    assert_harmonized_apply_filters_button
    assert_select 'a', text: "Reset filters"
  end

  test "webpages index preserves active filters in sort links" do
    get webpages_url, params: {
      seedurl: websites(:one).seedurl,
      scope: "all",
      term: "example",
      language: "en",
      archive_state: "active",
      url_kind: "public",
      rdfs_class: "Event",
      publishable: "true",
      page: "2"
    }

    follow_redirect! if response.redirect?
    assert_response :success
    assert_sort_link_preserves_filters(
      label: "Url",
      sort_key: "url",
      params: {
        seedurl: websites(:one).seedurl,
        scope: "all",
        term: "example",
        language: "en",
        archive_state: "active",
        url_kind: "public",
        rdfs_class: "Event",
        publishable: "true"
      }
    )
  end

  test "webpages index drops ignored publishable false and page params from canonical urls" do
    website, = build_transition_inspection_website(seedurl: "canonical-webpages-site")

    get webpages_url, params: {
      seedurl: website.seedurl,
      publishable: "false",
      page: "2",
      per_page: "1"
    }

    assert_response :redirect
    assert_redirected_to webpages_path(seedurl: website.seedurl)
  end

  test "webpages index defaults to active publishable event webpages for selected website" do
    website, active_publishable, archived_publishable, active_unpublishable, place_page = build_transition_inspection_website(seedurl: "default-scope-site")

    get webpages_url, params: { seedurl: website.seedurl }

    assert_response :success
    assert_includes @response.body, active_publishable.url
    assert_not_includes @response.body, archived_publishable.url
    assert_not_includes @response.body, active_unpublishable.url
    assert_not_includes @response.body, place_page.url
    assert_includes @response.body, "Showing 1 publishable event page for this website."
    assert_match(%r{href="/webpages\?(?:scope=all&amp;seedurl=#{website.seedurl}|seedurl=#{website.seedurl}&amp;scope=all)">Show all webpages}, @response.body)
    assert_select "a[href='#{webpage_path(active_publishable, return_to: webpages_path(seedurl: website.seedurl))}']", text: "Show"
  end

  test "webpages all-classes view hides historical Events unless explicitly requested" do
    website, active_publishable, archived_publishable, active_unpublishable, place_page = build_transition_inspection_website(seedurl: "all-scope-site")

    get webpages_url, params: { seedurl: website.seedurl, scope: "all" }

    assert_response :success
    assert_includes @response.body, active_publishable.url
    assert_not_includes @response.body, archived_publishable.url
    assert_includes @response.body, active_unpublishable.url
    assert_includes @response.body, place_page.url
    assert_includes @response.body, "Showing 3 matching webpages (old Events hidden by default)."
    assert_select ".webpage-index-summary p.muted", text: "3 HTTP(S) URLs · 0 non-HTTP URIs", count: 1
    assert_select ".webpage-index-summary p.muted", text: /Events 2 · People 0 · Places 1/, count: 1
    assert_select ".webpage-index-summary p.muted", text: "Event publishing: 1 publishable · 1 not publishable", count: 1
    assert_not_includes response.body, "Total website webpages (including historical records)"
    assert_select "input[name=event_state][value=active]", 1
    assert_select "input[name='scope'][value='all']", 1
    assert_match(%r{href="/webpages\?seedurl=#{website.seedurl}">Show publishable event pages}, @response.body)
  end

  test "all/history and old-only filters preserve archived Events for investigation" do
    website, active, old, unpublishable, place = build_transition_inspection_website(seedurl: "webpage-history-site")

    get webpages_url, params: { seedurl: website.seedurl, scope: "all", event_state: "all" }
    assert_response :success
    [active, old, unpublishable, place].each { |page| assert_select ".webpages-table a[href=?]", page.url, minimum: 1 }
    assert_select "input[name=event_state][value=all]", 1

    get webpages_url, params: { seedurl: website.seedurl, scope: "all", event_state: "archived" }
    assert_response :success
    assert_select ".webpages-table a[href=?]", old.url, minimum: 1
    [active, unpublishable, place].each { |page| assert_select ".webpages-table a[href=?]", page.url, count: 0 }
    assert_select "input[name=event_state][value=archived]", 1
    assert_select ".webpage-index-summary p.muted", count: 0

    # Existing archive-date drilldowns remain independent of the default history filter.
    get webpages_url, params: { seedurl: website.seedurl, scope: "all", archive_state: "archived" }
    follow_redirect! if response.redirect?
    assert_response :success
    assert_select ".webpages-table a[href=?]", old.url, minimum: 1
  end

  test "webpages all-scope JSON inventory remains complete for API consumers" do
    website, _, old, = build_transition_inspection_website(seedurl: "webpage-json-history")
    get webpages_url(format: :json), params: { seedurl: website.seedurl, scope: "all" }
    assert_response :success
    assert_includes JSON.parse(response.body).map { |row| row["url"] }, old.url
  end

    test "webpages index ignores page and per page for rendering and pagination controls" do
    website, active_publishable, = build_transition_inspection_website(seedurl: "no-pagination-site")
    extra_pages = 30.times.map do |index|
      webpage = Webpage.create!(
        url: "https://example.org/no-pagination-site/more-#{index}",
        language: "en",
        rdf_uri: "rdf:no-pagination-site:#{index}",
        rdfs_class: rdfs_classes(:one),
        website: website,
        archive_date: 5.days.from_now
      )
      create_publishable_statements_for(webpage)
      webpage
    end

    get webpages_url, params: { seedurl: website.seedurl, page: "2", per_page: "1" }
    assert_response :redirect
    follow_redirect!

    assert_response :success
    assert_includes @response.body, active_publishable.url
    extra_pages.each do |webpage|
      assert_includes @response.body, webpage.url
    end
    assert_select "input[name='per_page']", 0
    assert_select "a", text: "Previous page", count: 0
    assert_select "a", text: "Next page", count: 0
    assert_no_match(/Showing page \d+ of \d+\./, @response.body)
  end

  test "webpages index renders empty state" do
    get webpages_url, params: { term: "no-such-webpage-filter" }

    follow_redirect! if response.redirect?
    assert_response :success
    assert_select ".harmonized-table-empty-state", 1
  end

  test "webpages index shows website scoped summary and navigation" do
    website = Website.create!(
      name: "Scoped summary website",
      seedurl: "scoped-summary-website",
      graph_name: "https://example.org/scoped-summary-website",
      default_language: "en"
    )

    publishable_page = Webpage.create!(url: "https://example.org/events/scoped", language: "en", rdf_uri: "rdf:scoped:event", rdfs_class: rdfs_classes(:one), website: website)
    create_publishable_statements_for(publishable_page)
    Webpage.create!(url: "footlight:scoped:person", language: "en", rdf_uri: "rdf:scoped:person", rdfs_class: rdfs_classes(:person), website: website)

    get webpages_url, params: { seedurl: website.seedurl, scope: "all" }

    assert_response :success
    assert_includes @response.body, "Showing 2 matching webpages (old Events hidden by default)."
    assert_match(%r{href="/webpages\?(?:scope=all&amp;seedurl=#{website.seedurl}|seedurl=#{website.seedurl}&amp;scope=all)"}, @response.body)
    assert_match(%r{href="/webpages\?seedurl=#{website.seedurl}">Show publishable event pages}, @response.body)
    assert_select 'nav[aria-label="Current website"]' do
      assert_select 'a[href=?]', website_path(website), text: website.name
      assert_select 'a[href=?][aria-current=page]', webpages_path(seedurl: website.seedurl), text: "Webpages"
      assert_select 'a[href=?]', sources_path(seedurl: website.seedurl, selected: true, term: "xpath", per_page: 100), text: "Sources"
      assert_select 'a[href=?]', statements_path(seedurl: website.seedurl), text: "Statements"
    end
  end

  test "should get new" do
    get new_webpage_url
    assert_response :success
  end

  test "should create webpage" do
    assert_difference('Webpage.count') do
      post webpages_url, params: {
        return_to: "/webpages?seedurl=#{@webpage.website.seedurl}&scope=all",
        webpage: { language: @webpage.language, rdf_uri: @webpage.rdf_uri, rdfs_class_id: @webpage.rdfs_class_id, url: @webpage.url + "newwebpageurl", website_id: @webpage.website_id }
      }
    end

    assert_redirected_to "/webpages?seedurl=#{@webpage.website.seedurl}&scope=all"
  end

  test "should show webpage" do
    assert_read_only_page_does_not_fetch
    get webpage_url(@webpage)
    assert_response :success
    assert_select 'details[data-operator-context-card]', 0
    assert_includes @response.body, "Production transition"
    assert_includes @response.body, "Data actions"
    assert_includes @response.body, "JSON-LD"
    assert_includes @response.body, "Validation"
    assert_includes @response.body, "Page actions"
  end

  test "webpage show preserves safe return to links" do
    return_to = "/webpages?seedurl=#{@webpage.website.seedurl}&scope=all"

    get webpage_url(@webpage, return_to: return_to)

    assert_response :success
    assert_select "a[href='#{edit_webpage_path(@webpage, return_to: return_to)}']", text: "Edit"
    assert_match(%r{href="/webpages\?(?:seedurl=#{@webpage.website.seedurl}&amp;scope=all|scope=all&amp;seedurl=#{@webpage.website.seedurl})"}, @response.body)
  end

  test "webpage show uses one production transition section and avoids retired wording" do
    assert_read_only_page_does_not_fetch
    @webpage.website.update!(distillator_mode: "shadow")

    get webpage_url(@webpage)

    assert_response :success
    assert_includes @response.body, "Production transition"
    assert_includes @response.body, Distillator::RolloutCopy.label(:shadow)
    assert_includes @response.body, Distillator::RolloutCopy.description(:shadow)
    assert_not_includes @response.body, "Distillator rollout"
    assert_not_includes @response.body, "internal"
    assert_not_includes @response.body, "new cache"
    assert_not_includes @response.body, "phase I"
    assert_not_includes @response.body, "preview only"
  end

  test "webpage show does not fetch" do
    assert_read_only_page_does_not_fetch

    get webpage_url(@webpage)

    assert_response :success
  end

  test "public webpage heading keeps a direct source link with lazy hover preview" do
    assert_read_only_page_does_not_fetch
    webpage = webpages(:three)

    get webpage_path(webpage)
    assert_response :success
    assert_select "h1 a[href=?][target='_blank'][data-source-page-view=hover]", webpage.url, text: webpage.url
    assert_select "#source-page-preview[hidden] iframe:not([src])", count: 1

    get webpage_path(webpages(:one))
    assert_response :success
    assert_select "h1 a[data-source-page-view], #source-page-preview", count: 0
  end

  test "webpage pages render representative cache links without fetching" do
    assert_read_only_page_does_not_fetch
    website, webpage = create_test_website_with_webpage(
      distillator_mode: "active",
      seedurl: "active-cache-index",
      url: "http://example.com/active-cache-index"
    )
    # This test checks cache-link rendering on an operational page, not the
    # archive-only view. Its shared fixture otherwise has a past archive date.
    webpage.update!(archive_date: 2.days.from_now)

    get webpages_url, params: { seedurl: website.seedurl, scope: "all" }
    assert_response :success
    assert_includes @response.body, "<th>Active Cache</th>"
    assert_not_includes @response.body, "<th>Condenser Cache</th>"
    assert_includes @response.body, "Open active cache"
    assert_not_includes @response.body, "Open Condenser cache"
    assert_includes @response.body, "Active"
    assert_includes @response.body, "Production: Condenser"
    assert_includes @response.body, "/condenser/cache?term=#{CGI.escape(webpage.url)}"

    get webpage_url(webpage)
    assert_response :success
    assert_select 'details[data-operator-context-card]', 0
    assert_includes @response.body, "Active"
    assert_includes @response.body, "Production backend:</strong> Condenser"
    assert_includes @response.body, "Inspect legacy Wringer"
    assert_includes @response.body, "Diagnose refresh"
  end

  test "webpage show uses diagnostic next step for invalid cache urls" do
    assert_read_only_page_does_not_fetch
    website, webpage = create_test_website_with_webpage(
      distillator_mode: "legacy",
      seedurl: "footlight-invalid-cache",
      url: "footlight:test-id"
    )

    get webpage_url(webpage)

    assert_response :success
    assert_includes @response.body, "Invalid cache URL"
    assert_operator @response.body.scan("Invalid cache URL").length, :<=, 1
    assert_includes @response.body, "Use Diagnose refresh to inspect why this URL is not cache-inspectable."
    assert_not_includes @response.body, "Inspect Condenser cache before promotion"
    assert_includes @response.body, "Diagnose refresh"
  end

  test "should get edit" do
    get edit_webpage_url(@webpage)
    assert_response :success
  end

  test "should update webpage" do
    patch webpage_url(@webpage), params: {
      return_to: "/webpages?seedurl=#{@webpage.website.seedurl}",
      webpage: { language: @webpage.language, rdf_uri: @webpage.rdf_uri, rdfs_class_id: @webpage.rdfs_class_id, url: @webpage.url, website_id: @webpage.website_id }
    }
    assert_redirected_to "/webpages?seedurl=#{@webpage.website.seedurl}"
  end

  test "should destroy webpage" do
    assert_difference('Webpage.count', -1) do
      delete webpage_url(@webpage), params: { return_to: "/webpages?seedurl=#{@webpage.website.seedurl}&scope=all" }
    end

    assert_redirected_to "/webpages?seedurl=#{@webpage.website.seedurl}&scope=all"
  end

  test "unsafe return to falls back to a safe webpages path" do
    patch webpage_url(@webpage), params: {
      return_to: "https://evil.example/webpages",
      webpage: { language: @webpage.language, rdf_uri: @webpage.rdf_uri, rdfs_class_id: @webpage.rdfs_class_id, url: @webpage.url, website_id: @webpage.website_id }
    }

    assert_redirected_to webpage_url(@webpage)
  end

  private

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
        status: "ok"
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
end
