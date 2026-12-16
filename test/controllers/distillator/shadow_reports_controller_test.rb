require "test_helper"

class Distillator::ShadowReportsControllerTest < ActionDispatch::IntegrationTest
  test "partial fresh retrieval shows the failing URL and backend above collapsed diagnostics with truthful counts" do
    website, run, failed_url = completed_partial_fetch_report(backend: "Condenser")
    assert_read_only_page_does_not_fetch
    get distillator_shadow_report_site_path(website)
    assert_response :success
    assert_select '#transition-fetch-issues', count: 1 do
      assert_select 'td', text: failed_url
      assert_select 'td', text: "Condenser"
      assert_select 'td', text: /HTTP 503.*Service unavailable/
      assert_select 'form[action="/distillator/transition_checks"] input[name="check_options[sample_mode]"][value="all"]', count: 1
      assert_select 'form input[name="check_options[strictness]"][value="strict"]', count: 1
    end
    coverage = Nokogiri::HTML(@response.body).at_css('#transition-fetch-coverage').text.squish
    assert_includes coverage, "8/9 successful; 9 attempted"
    assert_includes coverage, "Wringer: 9/9 fresh results available"
    assert_includes coverage, "Both snapshots available: 8/9"
    assert_select '[data-check="statement_delta"]', text: /Pages compared: 8\/9/
    assert_no_match /selected 9, fetched 9/, @response.body
    assert_operator @response.body.index('id="transition-fetch-issues"'), :<, @response.body.index('id="transition-url-diagnostics"')
    assert_select '#transition-fetch-issues details', count: 0
    assert_select '#transition-url-diagnostics:not([open])', count: 1
    detail = Distillator::ShadowSiteDetail.call(website: website)
    assert_equal "fetch_parity", detail.primary_blocker.key
    assert_equal "fetch", detail.root_cause[:failed_layer]
    assert_equal "shadow", website.reload.distillator_mode
    assert_equal run.id, detail.completed_transition_run_id
  end

  test "missing Wringer snapshot identifies Wringer rather than asking for a Condenser refresh" do
    website, _, failed_url = completed_partial_fetch_report(backend: "Wringer")
    get distillator_shadow_report_site_path(website)
    assert_response :success
    assert_select '#transition-fetch-issues td', text: failed_url
    assert_select '#transition-fetch-issues td', text: "Wringer"
    assert_select '#transition-fetch-issues td', text: /Wringer timed out/
    coverage = Nokogiri::HTML(@response.body).at_css('#transition-fetch-coverage').text.squish
    assert_includes coverage, "9/9 successful; 9 attempted"
    assert_includes coverage, "Wringer: 8/9 fresh results available"
    assert_equal "legacy lookup", Distillator::ShadowSiteDetail.call(website: website).root_cause[:failed_layer]
  end

  test "a pending run offers follow instead of another retry for the previous failed comparison" do
    website, _, failed_url = completed_partial_fetch_report(backend: "Condenser")
    pending = Distillator::TransitionRun.request!(website: website).run
    get distillator_shadow_report_site_path(website)
    assert_response :success
    assert_select '#transition-fetch-issues td', text: failed_url
    assert_select '#retry-completed-transition-check', count: 0
    assert_select "#transition-fetch-issues a[href='#{distillator_transition_check_path(pending)}']", text: "Follow the running check"
    assert_includes @response.body, "Follow the running check and wait for its completed result."
  end

  test "historical fetch failures retain their URL without current retry guidance" do
    website, historical, failed_url = completed_partial_fetch_report(backend: "Condenser")
    publish_transition_fixture(website)
    get distillator_shadow_report_site_path(website), params: { run_id: historical.id }
    assert_response :success
    assert_select '#historical-transition-run', count: 1
    assert_select '#transition-fetch-issues td', text: failed_url
    assert_select '#retry-completed-transition-check', count: 0
  end
  test "shadow report renders successfully without fetching" do
    create_shadow_website(name: "Shadow alpha", seedurl: "shadow-alpha")
    create_regular_website(name: "Legacy alpha", seedurl: "legacy-alpha", mode: "legacy")
    create_regular_website(name: "Active alpha", seedurl: "active-alpha", mode: "active")

    assert_read_only_page_does_not_fetch

    get distillator_shadow_report_path

    assert_response :success
    assert_match "Transition Report", @response.body
    assert_match "Legacy sites", @response.body
    assert_match "Shadow sites", @response.body
    assert_match "Active sites", @response.body
    assert_match "Promotable sites", @response.body
    assert_match "Blockers across matching sites", @response.body
    assert_match "Failed fetch", @response.body
    assert_includes @response.body, "Transition checks are run by batch job. This page displays the latest result for each website."
    assert_no_cohort_source_requests
  end

  test "shadow report is the current link in the Transition workspace" do
    get distillator_shadow_report_path

    assert_response :success
    assert_select 'nav[aria-label="Condenser"] a[data-navigation-section="transition"][aria-current="true"]'
    assert_select 'nav[data-section-tabs="transition"] a[href=?][aria-current=page]', distillator_shadow_report_path,
      text: "Transition report"
  end

  test "shadow report lists shadow sites with summary actions only on the index" do
    website = create_shadow_website(name: "Shadow beta", seedurl: "shadow-beta")
    create_cache_for(website, url: "https://shadow-beta.example/event")

    assert_read_only_page_does_not_fetch

    get distillator_shadow_report_path

    assert_response :success
    assert_match "Shadow beta", @response.body
    assert_match "Production backend", @response.body
    assert_match "Wringer", @response.body
    assert_match "Readiness", @response.body
    assert_match "Severity", @response.body
    assert_match "Primary blocker", @response.body
    assert_match "Next action", @response.body
    assert_match "Latest report", @response.body
    assert_no_match "Compare Condenser vs Wringer", @response.body
    assert_no_match "Open active cache", @response.body
    assert_no_match "Latest attempt", @response.body
    assert_no_match "Latest successful refresh", @response.body
    assert_no_cohort_source_requests
  end

  test "shadow report shows cohort column filter and lavitrine rows" do
    website = create_shadow_website(name: "Hector Charland", seedurl: "hector-charland-com")
    create_cache_for(
      website,
      url: "https://hector-charland-com.example/event",
      signals: {
        "transport_success" => true,
        "content_success" => true,
        "representative_urls_checked" => true,
        "statement_count_delta_acceptable" => true
      }
    )

    get distillator_shadow_report_path

    assert_response :success
    assert_match "Cohort", @response.body
    assert_match "Current page", @response.body
    assert_match "La Vitrine pipeline", @response.body
    assert_includes @response.body, 'name="cohort"'
    assert_no_cohort_source_requests
  end

  test "shadow report defaults to bounded shadow-only results" do
    30.times do |index|
      create_shadow_website(name: format("Shadow %02d", index), seedurl: "shadow-only-#{index}")
    end
    create_regular_website(name: "Legacy site", seedurl: "legacy-shadow-report", mode: "legacy")
    create_regular_website(name: "Active site", seedurl: "active-shadow-report", mode: "active")

    get distillator_shadow_report_path

    assert_response :success
    assert_match "Shadow 00", @response.body
    assert_no_match %r{<tbody>.*Legacy site.*</tbody>}m, @response.body
    assert_no_match %r{<tbody>.*Active site.*</tbody>}m, @response.body
    assert_match "30 sites matched.", @response.body
    assert_includes @response.body, 'name="limit"'
  end

  test "shadow report supports filters sorting pagination and not checked visibility" do
    review = create_shadow_website(name: "Review queue", seedurl: "review-queue")
    blocked = create_shadow_website(name: "Blocked queue", seedurl: "blocked-queue")
    create_shadow_website(name: "Unknown queue", seedurl: "unknown-queue")
    create_regular_website(name: "Active queue", seedurl: "active-queue", mode: "active")

    create_cache_for(
      review,
      url: "https://review-queue.example/event",
      signals: { "transport_success" => true },
      primary_issue_key: "queue_it",
      primary_issue_label: "Queue-it waiting room",
      primary_issue_severity: "warning",
      health_status: "redirect_changed",
      health_severity: "low",
      redirected: true,
      final_url: "https://review-queue.example/redirected"
    )
    create_cache_for(
      blocked,
      url: "https://blocked-queue.example/event",
      signals: { "transport_success" => false, "content_success" => false, "primary_issue_key" => "timeout", "primary_issue_severity" => "failed" },
      primary_issue_key: "timeout",
      primary_issue_label: "Fetch timeout",
      primary_issue_severity: "failed",
      health_status: "attempt_failed",
      health_severity: "high"
    )

    publish_transition_fixture(review, defaults: { "fetch_parity" => { status: "checked" } })
    get distillator_shadow_report_path, params: { status: "review", term: "queue", sort: "website", direction: "asc", limit: "1" }
    follow_redirect! if response.redirect?

    assert_response :success
    assert_match "Review queue", @response.body
    assert_no_match "Blocked queue", @response.body
    assert_no_match "Unknown queue", @response.body
    assert_match "Apply filters", @response.body
    assert_match "Reset filters", @response.body
    assert_match(/name="limit"[^>]*value="1"/, @response.body)

    get distillator_shadow_report_path, params: { status: "not_checked" }

    assert_response :success
    assert_match "Unknown queue", @response.body
    assert_no_match "Active queue", @response.body
    assert_match "Not checked", @response.body
  end

  test "shadow report detail page renders without fetching" do
    website = create_shadow_website(name: "Detail site", seedurl: "detail-site")
    create_cache_for(website, url: "https://detail-site.example/event")

    assert_read_only_page_does_not_fetch
    Distillator::TransitionCheckRunner.expects(:call).never
    Distillator::FetchCacheStore.expects(:fetch).never
    Distillator::RefreshRunner.expects(:call).never
    ExportArtsdataService.expects(:call).never
    ExportArtsdataService.expects(:production_equivalent).never

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_match "This report is read-only.", @response.body
    assert_select ".transition-decision h2", count: 1
    assert_select ".transition-next-action", count: 1
    assert_match "Statement equivalence", @response.body
    assert_match "Fresh fetch parity", @response.body
    assert_match "Sampled URL diagnostics", @response.body
    assert_match "Checked scope", @response.body
    assert_match "Audit", @response.body
    assert_match "Recorded check evidence", @response.body
    assert_no_match "Raw legacy transition evidence", @response.body
    assert_no_match "Queue transition check", @response.body
    assert_match "Website batch jobs", @response.body
    assert_match "Inspect publishable event pages", @response.body
    assert_match "Open cache diagnostics", @response.body
    assert_no_match "Representative URL Matrix", @response.body
    assert_no_match "Fetch parity</strong>", @response.body
    assert_no_match "Run transition check", @response.body
    assert_operator @response.body.index('id="transition-report-summary"'), :<, @response.body.index('id="transition-url-diagnostics"')
  end

  test "shadow report row shows run batch check for shadow sites with missing evidence" do
    website = create_shadow_website(name: "Blocked evidence", seedurl: "blocked-evidence")
    create_cache_for(website, url: "https://blocked-evidence.example/event")

    get distillator_shadow_report_path

    assert_response :success
    assert_match "Run batch check", @response.body
    assert_match "Statement check not yet recorded", @response.body
  end

  test "shadow report detail shows promote to active when evidence is fresh and passing" do
    website = create_shadow_website(name: "Ready detail", seedurl: "ready-detail")
    url = "https://ready-detail.example/event"
    create_cache_for(
      website,
      url: url,
      signals: {
        "transport_success" => true,
        "content_success" => true,
        "statement_count_delta_acceptable" => true,
        "export_diff_checked" => true
      }
    )
    website.transition_evidences.create!(id: next_id, url: url, check_kind: "fetch_parity", status: "checked", checked_at: 1.hour.ago)
    website.transition_evidences.create!(id: next_id, url: url, check_kind: "statement_delta", status: "checked", statement_count_delta_acceptable: true, checked_at: 1.hour.ago)
    website.transition_evidences.create!(id: next_id, url: url, check_kind: "export_diff", status: "checked", export_diff_checked: true, checked_at: 1.hour.ago)

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_match "Promote to active", @response.body
    assert_select ".transition-decision--passed h2", text: "Ready to activate"
    decision_html = assert_select('#transition-report-summary').first.to_html
    assert_match "Export serializer compatibility", decision_html
    assert_match "Passed", decision_html
  end

  test "shadow report detail shows activate after review checklist for review-only parity differences" do
    website = create_shadow_website(name: "Review detail", seedurl: "review-detail")
    url = "https://review-detail.example/event"
    create_cache_for(
      website,
      url: url,
      signals: {
        "transport_success" => true,
        "content_success" => true,
        "statement_count_delta_acceptable" => true,
        "export_diff_checked" => true
      }
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "fetch_parity",
      status: "checked",
      checked_at: 1.hour.ago,
      details: {
        reason: "review_needed_difference",
        comparison_policy: "operator",
        representative_webpages: [url],
        representative_webpage_count: 1,
        candidate_webpage_count: 1,
        compare_summary: { review_needed_diffs: ["html_sha256"] }
      }
    )
    website.transition_evidences.create!(id: next_id, url: url, check_kind: "statement_delta", status: "checked", statement_count_delta_acceptable: true, checked_at: 1.hour.ago)
    website.transition_evidences.create!(id: next_id, url: url, check_kind: "export_diff", status: "checked", export_diff_checked: true, checked_at: 1.hour.ago)

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_match "Review before activating", @response.body
    assert_match "Review checklist", @response.body
    assert_match "Check statements page", @response.body
    assert_match "Open compare page", @response.body
    assert_select "form.website-transition-override-form textarea[name=?]", "reason", 0
    assert_no_match "Promote to active", @response.body
    assert_no_match "Activate anyway", @response.body
  end

  test "shadow report detail separates blocked activation from passing export and shows failed statement explanation" do
    website = create_shadow_website(name: "Blocked detail", seedurl: "blocked-detail")
    url = "https://blocked-detail.example/event"
    create_cache_for(
      website,
      url: url,
      signals: { "transport_success" => true, "content_success" => true }
    )
    webpage = website.webpages.find_by!(url: url)
    source = Source.create!(
      algorithm_value: "manual=Blocked detail dates",
      selected: true,
      selected_by: "test",
      language: "fr",
      render_js: false,
      property: properties(:six),
      website: website
    )
    statement = Statement.create!(
      cache: "",
      status: "problem",
      status_origin: "shadow_reports_controller_test",
      cache_refreshed: 1.hour.ago,
      cache_changed: 1.hour.ago,
      source: source,
      webpage: webpage,
      selected_individual: true
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "fetch_parity",
      status: "checked",
      checked_at: 1.hour.ago
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "statement_delta",
      status: "failed",
      statement_delta: 1,
      statement_count_delta_acceptable: false,
      checked_at: 1.hour.ago,
      details: {
        reason: "critical_statement_refresh_failed",
        representative_webpages: [url],
        representative_webpage_count: 1,
        candidate_webpage_count: 4,
        publishable_event_page_count: 4,
        selection_rule: Distillator::TransitionCheck::SELECTION_RULE,
        statements_refreshed_count: 1,
        statements_failed_count: 1,
        critical_statements_failed_count: 1,
        optional_statements_failed_count: 0,
        critical_failing_statement_ids: [statement.id],
        critical_failing_statements: [{ id: statement.id, webpage_url: url, source: "Dates / fr", severity: "blocker" }],
        refresh_errors: ["DSL returned blank result"]
      }
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "export_diff",
      status: "checked",
      export_diff_checked: true,
      checked_at: 1.hour.ago,
      details: { export_compared: true, export_basis: "current export vs production-equivalent export" }
    )

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_match "Blocked", @response.body
    assert_match %r{<strong>Statement equivalence</strong>.*Failed}m, @response.body
    assert_match %r{<strong>Fresh fetch parity</strong>.*Passed}m, @response.body
    assert_select '[data-check="export_diff"] .transition-result--passed', text: /Passed/
    assert_match "Critical statement refresh failed for 1 statement.", @response.body
    visible_html = @response.body.split('<summary>Audit</summary>').first
    assert_includes visible_html, "Recorded statement failures"
    assert_includes visible_html, "Blocking statement failures"
    assert_includes visible_html, "Blank DSL result - Dates / fr - 1 affected"
    assert_not_includes visible_html, "Statement ID: #{statement.id}"
    assert_match "Open the statement trace and fix the source before activating.", @response.body
    assert_match "Checked 1 of 4 publishable event pages.", @response.body
    assert_no_match "Publishable event pages: 4", @response.body
    assert_no_match "Sampled count: 1", @response.body
    assert_match Distillator::TransitionCheck::SELECTION_RULE, @response.body
    assert_match "This check used a limited sample of representative webpages.", @response.body
    assert_select ".transition-decision--failed h2", text: "Blocked — stay in Shadow"
  end

  test "shadow report detail shows optional statement warnings separately without blocking activation" do
    website = create_shadow_website(name: "Optional statement warning detail", seedurl: "optional-statement-warning-detail")
    url = "https://optional-statement-warning-detail.example/event"
    create_cache_for(
      website,
      url: url,
      signals: { "transport_success" => true, "content_success" => true }
    )
    webpage = website.webpages.find_by!(url: url)
    statement = Statement.create!(
      cache: "",
      status: "problem",
      status_origin: "shadow_reports_controller_test",
      cache_refreshed: 1.hour.ago,
      cache_changed: 1.hour.ago,
      source: Source.create!(
        algorithm_value: "manual=Optional warning description",
        selected: true,
        selected_by: "test",
        language: "en",
        render_js: false,
        property: properties(:five),
        website: website
      ),
      webpage: webpage,
      selected_individual: true
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "fetch_parity",
      status: "checked",
      checked_at: 1.hour.ago
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "statement_delta",
      status: "warning",
      statement_delta: 0,
      statement_count_delta_acceptable: true,
      checked_at: 1.hour.ago,
      details: {
        reason: "optional_statement_refresh_warning",
        representative_webpages: [url],
        representative_webpage_count: 1,
        candidate_webpage_count: 4,
        publishable_event_page_count: 4,
        selection_rule: Distillator::TransitionCheck::SELECTION_RULE,
        statements_refreshed_count: 4,
        statements_failed_count: 1,
        critical_statements_failed_count: 0,
        optional_statements_failed_count: 1,
        optional_failing_statement_ids: [statement.id],
        optional_failing_statements: [{ id: statement.id, webpage_url: url, source: "Description / en", severity: "warning" }],
        refresh_errors: ["DSL returned blank result"]
      }
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "export_diff",
      status: "checked",
      export_diff_checked: true,
      checked_at: 1.hour.ago,
      details: { export_compared: true, export_basis: "current export vs production-equivalent export" }
    )

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_match "Review before activating", @response.body
    assert_match "Critical statements passed; optional statement refresh warnings need review.", @response.body
    assert_includes @response.body, "Optional statement warnings"
    assert_includes @response.body, "Blank DSL result - Description / en - 1 affected"
    assert_no_match "Critical statement refresh failed", @response.body
    assert_no_match "Cannot activate yet: statements check failed.", @response.body
    assert_no_match "Blocking statement failures", @response.body
    assert_no_match "Do not activate yet", @response.body
  end

  test "shadow report detail shows legacy generic statement failure without fake split counts" do
    website = create_shadow_website(name: "Legacy statement detail", seedurl: "legacy-statement-detail")
    url = "https://legacy-statement-detail.example/event"
    create_cache_for(
      website,
      url: url,
      signals: { "transport_success" => true, "content_success" => true }
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "fetch_parity",
      status: "checked",
      checked_at: 1.hour.ago
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "statement_delta",
      status: "failed",
      statement_delta: 99,
      statement_count_delta_acceptable: false,
      checked_at: 1.hour.ago,
      details: {
        reason: "statement_refresh_failed",
        representative_webpages: [url],
        representative_webpage_count: 1,
        statements_failed_count: 99,
        refresh_errors: ["InvalidURL from json_url"]
      }
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "export_diff",
      status: "checked",
      export_diff_checked: true,
      checked_at: 1.hour.ago
    )

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_match "Legacy statement check failed before critical/optional classification was available.", @response.body
    assert_match "Rerun the transition batch check to record current statement evidence with critical/optional classification.", @response.body
    assert_match "Legacy statement failures recorded: 99", @response.body
    assert_no_match "Statement failures: 0", @response.body
    assert_no_match "Critical statement failures: 0", @response.body
    assert_no_match "Optional statement warnings: 99", @response.body
  end

  test "shadow report detail shows split optional warning evidence without blocked wording" do
    website = create_shadow_website(name: "Split warning detail", seedurl: "split-warning-detail")
    url = "https://split-warning-detail.example/event"
    create_cache_for(
      website,
      url: url,
      signals: { "transport_success" => true, "content_success" => true }
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "fetch_parity",
      status: "checked",
      checked_at: 1.hour.ago
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "statement_delta",
      status: "warning",
      statement_delta: 0,
      statement_count_delta_acceptable: true,
      checked_at: 1.hour.ago,
      details: {
        reason: "optional_statement_refresh_warning",
        representative_webpages: [url],
        representative_webpage_count: 1,
        statements_failed_count: 99,
        critical_statements_failed_count: 0,
        optional_statements_failed_count: 99
      }
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "export_diff",
      status: "checked",
      export_diff_checked: true,
      checked_at: 1.hour.ago
    )

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_match "Review before activating", @response.body
    assert_match "Optional statement warnings: 99", @response.body
    assert_no_match "Do not activate yet", @response.body
    assert_no_match "Statement refresh found 99 failing statements.", @response.body
  end

  test "shadow report detail shows previous evidence warning when a newer batch check was requested" do
    website = create_shadow_website(name: "Pending report detail", seedurl: "pending-report-detail")
    url = "https://pending-report-detail.example/event"
    create_cache_for(website, url: url)
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "fetch_parity",
      status: "checked",
      checked_at: Time.zone.parse("2026-05-25 12:00:00")
    )
    publish_transition_fixture(website, at: Time.zone.parse("2026-05-25 12:00:00"))
    Distillator::TransitionRun.request!(website: website)

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_match "Latest completed evidence:", @response.body
    assert_match "Run ##{website.latest_transition_run.id}: Queued", @response.body
  end

  test "shadow report detail shows statements not evaluated when fetch failed before statement refresh" do
    website = create_shadow_website(name: "Fetch blocked detail", seedurl: "fetch-blocked-detail")
    url = "https://fetch-blocked-detail.example/event"
    create_cache_for(
      website,
      url: url,
      signals: { "transport_success" => false, "content_success" => false },
      health_status: "empty_body",
      health_severity: "high",
      primary_issue_key: "empty_body",
      primary_issue_label: "Empty body",
      primary_issue_severity: "failed"
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "statement_delta",
      status: "pending",
      checked_at: 1.hour.ago,
      details: {
        reason: "fetch_failed_before_statement_refresh",
        representative_webpages: [url],
        representative_webpage_count: 1,
        candidate_webpage_count: 1,
        selection_rule: Distillator::TransitionCheck::SELECTION_RULE,
        statements_refreshed_count: 0,
        statements_failed_count: 0
      }
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "export_diff",
      status: "checked",
      export_diff_checked: true,
      checked_at: 1.hour.ago,
      details: { export_compared: true, export_basis: "current export vs production-equivalent export" }
    )

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "failed", details: { reason: "cache_health_failed" } } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_match %r{<strong>Statement equivalence</strong>.*Not evaluated}m, @response.body
    assert_match %r{<strong>Fresh fetch parity</strong>.*Failed}m, @response.body
    assert_match "Fetch failed before statements could be refreshed.", @response.body
    assert_match "Fix the fetch/cache failure first, then rerun the transition batch check.", @response.body
    assert_select '[data-check="export_diff"] .transition-result--passed', text: /Passed/
    assert_no_match "failed on 0 representative webpages", @response.body
    assert_operator @response.body.scan("Cannot promote yet").count, :<=, 1
  end

  test "fetch blocker shows direct cache links and audit uses causal labels" do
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
    website = create_shadow_website(name: "Fetch links detail", seedurl: "fetch-links-detail")
    url = "https://www.dansedanse.ca/fr/spectacles/message-in-a-bottle-sting-kate-prince"
    cache = create_cache_for(
      website,
      url: url,
      signals: {
        "transport_success" => true,
        "content_success" => false,
        "policy_action" => "abort_update",
        "content_rejected" => true,
        "content_type" => "html",
        "fetched_body_state" => "non_empty",
        "fetched_body_bytes" => 2048,
        "stored_body_state" => "not_stored",
        "stored_body_bytes" => 0,
        "storage_decision" => "abort_update",
        "cache_body_empty_after_abort" => true,
        "primary_issue_match" => {
          "source" => "body_text",
          "pattern" => "Une erreur est survenue",
          "snippet" => "Une erreur est survenue. Veuillez reessayer."
        }
      },
      health_status: "content_rejected",
      health_severity: "high",
      primary_issue_key: "generic_error_text",
      primary_issue_label: "Generic error text observed",
      primary_issue_severity: "failed"
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "fetch_parity",
      status: "failed",
      checked_at: 1.hour.ago,
      primary_issue_key: "generic_error_text",
      details: { reason: "cache_health_failed" }
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "statement_delta",
      status: "pending",
      checked_at: 1.hour.ago,
      details: {
        reason: "fetch_failed_before_statement_refresh",
        representative_webpages: [url],
        representative_webpage_count: 1,
        candidate_webpage_count: 1,
        selection_rule: Distillator::TransitionCheck::SELECTION_RULE,
        statements_refreshed_count: 0,
        statements_failed_count: 0
      }
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "export_diff",
      status: "pending",
      checked_at: 1.hour.ago,
      details: {
        reason: "fetch_failed_before_export_comparison",
        representative_webpages: [url],
        representative_webpage_count: 1,
        candidate_webpage_count: 1,
        export_compared: false,
        export_basis: "current export vs production-equivalent export"
      }
    )

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_select 'nav[aria-label="Current website"]' do
      assert_select 'a[href=?]', website_path(website), text: website.name
      assert_select 'a[href=?]', webpages_path(seedurl: website.seedurl), text: "Webpages"
    end
    assert_match "Condenser fetch/cache failed for one or more sampled URLs.", @response.body
    assert_select ".transition-recorded-failure, #transition-fetch-comparison-findings", minimum: 1
    assert_select '[data-check="statement_delta"] .transition-result--neutral', text: /Not evaluated/
    assert_match "Fetch failed before statements could be refreshed.", @response.body
    assert_match "Fresh fetch parity", @response.body
    assert_match "generic_error_text", @response.body
    assert_match "High: Generic error text observed", @response.body
    assert_match "Latest attempt", @response.body
    assert_match "Latest successful refresh", @response.body
    assert_match "Open failed cache result", @response.body
    assert_match "Compare Condenser vs Wringer", @response.body
    assert_match "Compare extracted statements", @response.body
    assert_match "Open active Wringer cache", @response.body
    assert_match "Open Condenser cache", @response.body
    assert_match CGI.escape(url), @response.body
    assert_match distillator_cache_path(cache), @response.body
    assert_match "not evaluated", @response.body
    assert_match "Blocked by fetch", @response.body
    assert_no_match %r{Statements</td>\s*<td>missing</td>}m, @response.body
    assert_no_match %r{Export</td>\s*<td>missing</td>}m, @response.body
  end

  test "shadow report detail distinguishes a latest condenser empty body failure" do
    website = create_shadow_website(name: "Latest attempt failed", seedurl: "latest-attempt-failed")
    url = "https://latest-attempt-failed.example/event"
    create_cache_for(
      website,
      url: url,
      signals: { "transport_success" => true, "content_success" => true },
      health_status: "healthy",
      health_severity: "ok"
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "fetch_parity",
      status: "failed",
      checked_at: Time.current,
      primary_issue_key: "empty_body",
      details: {
        attempted_condenser_fetch: true,
        comparison_performed: false,
        representative_urls_checked: true,
        reason: "empty_body"
      }
    )

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_match "Latest Condenser attempt failed: empty body.", @response.body
    assert_match "Attempted Condenser fetch: yes", @response.body
  end

  test "shadow report detail distinguishes legacy lookup failure from condenser failure" do
    website = create_shadow_website(name: "Legacy lookup failed", seedurl: "legacy-lookup-failed")
    url = "https://legacy-lookup-failed.example/event"
    create_cache_for(
      website,
      url: url,
      signals: { "transport_success" => true, "content_success" => true },
      health_status: "healthy",
      health_severity: "ok"
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "fetch_parity",
      status: "checked",
      checked_at: Time.current,
      details: {
        attempted_condenser_fetch: true,
        condenser_fetch_success: true,
        comparison_performed: false,
        legacy_lookup_status: "missing_config",
        legacy_lookup_error: "missing_config",
        representative_urls_checked: true,
        reason: "legacy_lookup_missing_config"
      }
    )

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_match "Condenser fetch passed, but legacy Wringer lookup is missing staging configuration.", @response.body
    assert_match "Condenser fetch: passed", @response.body
    assert_match "Legacy lookup status: missing_config", @response.body
  end

  test "shadow report detail distinguishes unreachable legacy lookup from condenser failure" do
    website = create_shadow_website(name: "Legacy lookup unreachable", seedurl: "legacy-lookup-unreachable")
    url = "https://legacy-lookup-unreachable.example/event"
    create_cache_for(
      website,
      url: url,
      signals: { "transport_success" => true, "content_success" => true },
      health_status: "healthy",
      health_severity: "ok"
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "fetch_parity",
      status: "checked",
      checked_at: Time.current,
      details: {
        attempted_condenser_fetch: true,
        condenser_fetch_success: true,
        comparison_performed: false,
        legacy_lookup_status: "unreachable",
        legacy_lookup_error: "connection refused",
        representative_urls_checked: true,
        reason: "legacy_lookup_unreachable"
      }
    )

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_match "Condenser fetch passed, but legacy Wringer lookup failed.", @response.body
    assert_match "Condenser fetch: passed", @response.body
    assert_match "Legacy lookup status: unreachable", @response.body
    assert_match "Legacy lookup error: connection refused", @response.body
  end

  test "shadow report detail distinguishes body omitted legacy lookup from condenser failure" do
    website = create_shadow_website(name: "Legacy body omitted", seedurl: "legacy-body-omitted")
    url = "https://legacy-body-omitted.example/event"
    create_cache_for(
      website,
      url: url,
      signals: { "transport_success" => true, "content_success" => true },
      health_status: "healthy",
      health_severity: "ok"
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "fetch_parity",
      status: "checked",
      checked_at: Time.current,
      details: {
        attempted_condenser_fetch: true,
        condenser_fetch_success: true,
        comparison_performed: false,
        legacy_lookup_status: "body_omitted",
        legacy_lookup_error: "legacy_body_omitted",
        representative_urls_checked: true,
        reason: "legacy_lookup_body_omitted"
      }
    )

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_match "Condenser fetch passed, but legacy Wringer body was omitted from the comparison endpoint.", @response.body
    assert_match "Condenser fetch: passed", @response.body
    assert_match "Legacy lookup status: body_omitted", @response.body
    assert_match "Legacy lookup error: legacy_body_omitted", @response.body
    assert_match "Verify the legacy Wringer body endpoint or compare using the legacy inspection link.", @response.body
    assert_no_match "Activate after review", @response.body
    assert_no_match "Review checklist", @response.body
    assert_no_match "Promote to active", @response.body
  end

  test "shadow report detail shows every sampled representative url with cache links and distinguishes parity mismatch from fetch failure" do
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
    website = create_shadow_website(name: "Sample visibility detail", seedurl: "sample-visibility-detail")
    primary_url = "https://sample-visibility-detail.example/future-one"
    secondary_url = "https://sample-visibility-detail.example/future-two"
    create_cache_for(
      website,
      url: primary_url,
      html: "<html><title>Shared title</title><body>cached html differs</body></html>",
      body: "",
      signals: {
        "transport_success" => true,
        "content_success" => true,
        "content_type" => "html",
        "stored_body_bytes" => 0,
        "fetched_body_bytes" => 2048
      },
      health_status: "healthy",
      health_severity: "ok"
    )
    website.transition_evidences.create!(
      id: next_id,
      url: primary_url,
      check_kind: "fetch_parity",
      status: "failed",
      checked_at: 1.hour.ago,
      details: {
        reason: "cache_compare_blocking_regression",
        representative_webpages: [primary_url, secondary_url],
        representative_webpage_count: 2,
        candidate_webpage_count: 4,
        publishable_event_page_count: 4,
        selection_rule: Distillator::TransitionCheck::SELECTION_RULE,
        attempted_condenser_fetch: true,
        condenser_fetch_success: true,
        comparison_performed: true,
        representative_url_results: [
          {
            url: primary_url,
            webpage_id: website.webpages.find_by(url: primary_url)&.id,
            fetch_status: "passed",
            fetch_reason: "ok",
            legacy_lookup_status: "ok",
            comparison_status: "failed"
          },
          {
            url: secondary_url,
            fetch_status: "passed",
            fetch_reason: "ok",
            legacy_lookup_status: "ok",
            comparison_status: "review"
          }
        ],
        compare_summary: {
          blocking_regressions: ["html_sha256"],
          metadata_only_diffs: [],
          review_needed_diffs: %w[content_type final_url transport_success content_success],
          unknown_diffs: []
        }
      }
    )

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_select ".transition-recorded-failure, #transition-fetch-comparison-findings", minimum: 1
    assert_select '#transition-fetch-comparison-findings', text: /Recorded fetch evidence/
    assert_match "Condenser and Wringer have a blocking parity mismatch.", @response.body
    assert_no_match "Fetch/cache failed for the representative URL.", @response.body
    assert_match "Sampled URL diagnostics", @response.body
    assert_match primary_url, @response.body
    assert_match secondary_url, @response.body
    assert_operator @response.body.scan("Compare Condenser vs Wringer").count, :>=, 2
    assert_operator @response.body.scan("Compare extracted statements").count, :>=, 2
    assert_operator @response.body.scan("Open active Wringer cache").count, :>=, 2
    assert_operator @response.body.scan("Open Condenser cache").count, :>=, 2
    assert_match "Checked 2 of 4 publishable event pages.", @response.body
  end

  test "shadow report detail matrix renders three sampled urls with distinct outcomes and actions" do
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
    website = create_shadow_website(name: "Three row detail", seedurl: "three-row-detail")
    url_one = "https://three-row-detail.example/one"
    url_two = "https://three-row-detail.example/two"
    url_three = "https://three-row-detail.example/three"
    create_cache_for(website, url: url_one, signals: { "transport_success" => true, "content_success" => true }, health_status: "healthy", health_severity: "ok")
    website.webpages.create!(id: next_id, url: url_two, language: "en", rdf_uri: "rdf:two", rdfs_class: rdfs_classes(:one))
    website.webpages.create!(id: next_id, url: url_three, language: "en", rdf_uri: "rdf:three", rdfs_class: rdfs_classes(:one))
    website.transition_evidences.create!(
      id: next_id,
      url: url_one,
      check_kind: "fetch_parity",
      status: "checked",
      checked_at: 1.hour.ago,
      details: {
        reason: "review_needed_difference",
        failed_layer: "cache_compare",
        affected_url_count: 2,
        representative_webpages: [url_one, url_two, url_three],
        representative_webpage_count: 3,
        candidate_webpage_count: 3,
        representative_url_results: [
          { url: url_one, webpage_id: website.webpages.find_by(url: url_one).id, fetch_status: "passed", fetch_reason: "ok", legacy_lookup_status: "ok", comparison_status: "passed" },
          { url: url_two, webpage_id: website.webpages.find_by(url: url_two).id, fetch_status: "passed", fetch_reason: "ok", legacy_lookup_status: "body_omitted", legacy_lookup_error: "legacy_body_omitted", comparison_status: "review" },
          { url: url_three, webpage_id: website.webpages.find_by(url: url_three).id, fetch_status: "failed", fetch_reason: "cache_health_failed", legacy_lookup_status: nil, comparison_status: "unknown" }
        ],
        compare_summary: { blocking_regressions: [], metadata_only_diffs: [], review_needed_diffs: ["body"], unknown_diffs: [] }
      }
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url_one,
      check_kind: "statement_delta",
      status: "failed",
      checked_at: 1.hour.ago,
      details: {
        representative_webpages: [url_one, url_two, url_three],
        representative_webpage_count: 3,
        candidate_webpage_count: 3,
        representative_url_statement_results: [
          { url: url_one, status: "passed", reason: "ok" },
          { url: url_two, status: "failed", reason: "statement_delta" },
          { url: url_three, status: "blocked_by_fetch", reason: "cache_health_failed" }
        ]
      }
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url_one,
      check_kind: "export_diff",
      status: "failed",
      export_diff_status: "failed",
      checked_at: 1.hour.ago,
      details: {
        reason: "export_generation_failed",
        representative_webpages: [url_one, url_two, url_three],
        representative_webpage_count: 3,
        candidate_webpage_count: 3,
        representative_url_export_results: [
          { url: url_one, status: "checked", reason: "ok" },
          { url: url_two, status: "failed", reason: "export_generation_failed" },
          { url: url_three, status: "blocked_by_fetch", reason: "cache_health_failed" }
        ]
      }
    )

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_match "Sampled URL diagnostics", @response.body
    assert_match url_one, @response.body
    assert_match url_two, @response.body
    assert_match url_three, @response.body
    assert_match "Passed", @response.body
    assert_match "Body omitted", @response.body
    assert_match "Failed", @response.body
    assert_operator @response.body.scan("Compare Condenser vs Wringer").count, :>=, 3
    assert_operator @response.body.scan("Compare extracted statements").count, :>=, 3
    assert_operator @response.body.scan("Open webpage record").count, :>=, 3
  end

  test "shadow report detail shows one failed representative fetch out of three without marking statements and export as fully passed" do
    website = create_shadow_website(name: "Partial fetch detail", seedurl: "partial-fetch-detail")
    url_one = "https://partial-fetch-detail.example/one"
    url_two = "https://partial-fetch-detail.example/two"
    url_three = "https://partial-fetch-detail.example/three"
    create_cache_for(website, url: url_one, signals: { "transport_success" => true, "content_success" => true }, health_status: "healthy", health_severity: "ok")
    website.webpages.create!(id: next_id, url: url_two, language: "en", rdf_uri: "rdf:two", rdfs_class: rdfs_classes(:one))
    website.webpages.create!(id: next_id, url: url_three, language: "en", rdf_uri: "rdf:three", rdfs_class: rdfs_classes(:one))
    website.transition_evidences.create!(
      id: next_id,
      url: url_one,
      check_kind: "fetch_parity",
      status: "failed",
      checked_at: 1.hour.ago,
      details: {
        reason: "cache_health_failed",
        failed_layer: "fetch",
        affected_url_count: 1,
        representative_webpages: [url_one, url_two, url_three],
        representative_webpage_count: 3,
        candidate_webpage_count: 3,
        representative_url_results: [
          { url: url_one, webpage_id: website.webpages.find_by(url: url_one).id, fetch_status: "passed", fetch_reason: "ok", legacy_lookup_status: "ok", comparison_status: "passed" },
          { url: url_two, webpage_id: website.webpages.find_by(url: url_two).id, fetch_status: "passed", fetch_reason: "ok", legacy_lookup_status: "ok", comparison_status: "passed" },
          { url: url_three, webpage_id: website.webpages.find_by(url: url_three).id, fetch_status: "failed", fetch_reason: "cache_health_failed", legacy_lookup_status: nil, comparison_status: "unknown" }
        ]
      }
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url_one,
      check_kind: "statement_delta",
      status: "pending",
      checked_at: 1.hour.ago,
      details: {
        reason: "partial_fetch_failed_before_statement_refresh",
        representative_webpages: [url_one, url_two, url_three],
        representative_webpage_count: 3,
        candidate_webpage_count: 3,
        representative_url_statement_results: [
          { url: url_one, status: "passed", reason: "ok" },
          { url: url_two, status: "passed", reason: "ok" },
          { url: url_three, status: "blocked_by_fetch", reason: "cache_health_failed" }
        ]
      }
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url_one,
      check_kind: "export_diff",
      status: "pending",
      export_diff_checked: false,
      export_diff_status: "partial",
      checked_at: 1.hour.ago,
      details: {
        reason: "partial_fetch_failed_before_export_comparison",
        representative_webpages: [url_one, url_two, url_three],
        representative_webpage_count: 3,
        candidate_webpage_count: 3,
        representative_url_export_results: [
          { url: url_one, status: "checked", reason: "ok" },
          { url: url_two, status: "checked", reason: "ok" },
          { url: url_three, status: "blocked_by_fetch", reason: "cache_health_failed" }
        ]
      }
    )

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_select '#transition-fetch-issues td', text: "Condenser"
    assert_select '#transition-fetch-issues td', text: url_three
    assert_select '#transition-fetch-issues td', text: /detailed error was not recorded/
    assert_match "Statement equivalence", @response.body
    assert_select '.transition-check-results > li', count: 3
    assert_match "Fresh fetch parity", @response.body
    assert_select '#transition-fetch-issues tbody tr', count: 1
    assert_match url_one, @response.body
    assert_match url_two, @response.body
    assert_match url_three, @response.body
    assert_match "Blocked by fetch", @response.body
    assert_match "Inconclusive", @response.body
    assert_no_match "Export comparison passed.", @response.body
    assert_no_match "Statements check passed.", @response.body
  end

  test "shadow report detail does not block statements and export by fetch when fetch passed but comparison failed" do
    website = create_shadow_website(name: "Actual failing layer detail", seedurl: "actual-failing-layer-detail")
    url = "https://actual-failing-layer-detail.example/event"
    create_cache_for(website, url: url, signals: { "transport_success" => true, "content_success" => true }, health_status: "healthy", health_severity: "ok")
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "fetch_parity",
      status: "failed",
      checked_at: 1.hour.ago,
      details: {
        reason: "cache_compare_blocking_regression",
        failed_layer: "cache_compare",
        affected_url_count: 1,
        attempted_condenser_fetch: true,
        condenser_fetch_success: true,
        comparison_performed: true,
        legacy_lookup_status: "ok",
        representative_webpages: [url],
        representative_webpage_count: 1,
        candidate_webpage_count: 1,
        representative_url_results: [
          { url: url, webpage_id: website.webpages.find_by(url: url).id, fetch_status: "passed", fetch_reason: "ok", legacy_lookup_status: "ok", comparison_status: "failed" }
        ],
        compare_summary: { blocking_regressions: ["html_sha256"], metadata_only_diffs: [], review_needed_diffs: [], unknown_diffs: [] }
      }
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "statement_delta",
      status: "failed",
      checked_at: 1.hour.ago,
      details: {
        reason: "statement_refresh_failed",
        representative_webpages: [url],
        representative_webpage_count: 1,
        candidate_webpage_count: 1,
        representative_url_statement_results: [{ url: url, status: "failed", reason: "statement_refresh_failed" }]
      }
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "export_diff",
      status: "failed",
      export_diff_status: "failed",
      checked_at: 1.hour.ago,
      details: {
        reason: "export_generation_failed",
        representative_webpages: [url],
        representative_webpage_count: 1,
        candidate_webpage_count: 1,
        representative_url_export_results: [{ url: url, status: "failed", reason: "export_generation_failed" }]
      }
    )

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_no_match "Fetch/cache failed for the representative URL.", @response.body
    decision_html = assert_select('#transition-report-summary').first.to_html
    assert_no_match "Blocked by fetch", decision_html
    assert_no_match "blocked by fetch", decision_html
    assert_match "Condenser and Wringer have a blocking parity mismatch.", @response.body
    assert_match "statement refresh failed", @response.body.downcase
    assert_match "export generation failed", @response.body.downcase
  end

  test "shadow report detail shows timeout budget as fetch root cause without claiming export passed" do
    website = create_shadow_website(name: "Timeout detail", seedurl: "timeout-detail")
    url_one = "https://timeout-detail.example/one"
    url_two = "https://timeout-detail.example/two"
    create_cache_for(website, url: url_one, signals: { "transport_success" => true, "content_success" => true }, health_status: "healthy", health_severity: "ok")
    website.webpages.create!(id: next_id, url: url_two, language: "en", rdf_uri: "rdf:two", rdfs_class: rdfs_classes(:one))
    website.transition_evidences.create!(
      id: next_id,
      url: url_one,
      check_kind: "fetch_parity",
      status: "failed",
      checked_at: 1.hour.ago,
      details: {
        reason: "transition_check_timeout_budget_exceeded",
        failed_layer: "fetch",
        affected_url_count: 1,
        representative_webpages: [url_one, url_two],
        representative_webpage_count: 2,
        candidate_webpage_count: 2,
        representative_url_results: [
          { url: url_one, webpage_id: website.webpages.find_by(url: url_one).id, fetch_status: "passed", fetch_reason: "ok", legacy_lookup_status: "ok", comparison_status: "passed" },
          { url: url_two, webpage_id: website.webpages.find_by(url: url_two).id, fetch_status: "failed", fetch_reason: "transition_check_timeout_budget_exceeded", legacy_lookup_status: nil, comparison_status: "not_performed" }
        ]
      }
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url_one,
      check_kind: "statement_delta",
      status: "pending",
      checked_at: 1.hour.ago,
      details: {
        reason: "transition_check_timeout_budget_exceeded",
        representative_webpages: [url_one, url_two],
        representative_webpage_count: 2,
        candidate_webpage_count: 2,
        representative_url_statement_results: [
          { url: url_one, status: "inconclusive", reason: "transition_check_timeout_budget_exceeded" },
          { url: url_two, status: "blocked_by_fetch", reason: "transition_check_timeout_budget_exceeded" }
        ]
      }
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url_one,
      check_kind: "export_diff",
      status: "pending",
      export_diff_checked: false,
      export_diff_status: "pending",
      checked_at: 1.hour.ago,
      details: {
        reason: "transition_check_timeout_budget_exceeded",
        representative_webpages: [url_one, url_two],
        representative_webpage_count: 2,
        candidate_webpage_count: 2,
        representative_url_export_results: [
          { url: url_one, status: "inconclusive", reason: "transition_check_timeout_budget_exceeded" },
          { url: url_two, status: "blocked_by_fetch", reason: "transition_check_timeout_budget_exceeded" }
        ]
      }
    )

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_select '#transition-fetch-issues td', text: "Transition check"
    assert_select '#transition-fetch-issues td', text: url_two
    assert_select '#transition-fetch-issues td', text: /Runtime budget reached/
    assert_match "Statement equivalence", @response.body
    assert_select '.transition-check-results > li', count: 3
    assert_match "Fresh fetch parity", @response.body
    assert_select '#transition-fetch-issues tbody tr', count: 1
    assert_match "Transition check reached its runtime budget before all sampled URLs were fetched.", @response.body
    assert_match "Timed out", @response.body
    assert_match "Blocked by fetch", @response.body
    assert_no_match "Export comparison passed.", @response.body
  end

  test "shadow report detail keeps representative checked count honest across tiers" do
    website = create_shadow_website(name: "Honest candidate count", seedurl: "honest-candidate-count")
    url = "https://honest-candidate-count.example/future-one"
    create_cache_for(
      website,
      url: url,
      signals: { "transport_success" => true, "content_success" => true },
      health_status: "healthy",
      health_severity: "ok"
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "statement_delta",
      status: "checked",
      statement_count_delta_acceptable: true,
      checked_at: 1.hour.ago,
      details: {
        representative_webpages: [
          "https://honest-candidate-count.example/future-one",
          "https://honest-candidate-count.example/future-two"
        ],
        representative_webpage_count: 2,
        candidate_webpage_count: 9,
        publishable_event_page_count: 9,
        selected_candidate_tier_count: 9,
        selection_rule: Distillator::TransitionCheck::SELECTION_RULE
      }
    )
    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "export_diff",
      status: "checked",
      export_diff_checked: true,
      checked_at: 1.hour.ago,
      details: {
        representative_webpages: [
          "https://honest-candidate-count.example/future-one",
          "https://honest-candidate-count.example/future-two"
        ],
        representative_webpage_count: 2,
        candidate_webpage_count: 9,
        publishable_event_page_count: 9,
        selected_candidate_tier_count: 9,
        export_compared: true,
        export_basis: "current export vs production-equivalent export"
      }
    )

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_match "Checked 2 of 9 publishable event pages.", @response.body
    assert_match "This check used a limited sample of representative webpages.", @response.body
  end

  test "diagnostics is read only and does not render transition check button or trailing separator" do
    website = create_shadow_website(name: "Diagnostics detail", seedurl: "diagnostics-detail")
    url = "https://diagnostics-detail.example/event"
    create_cache_for(website, url: url)

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    audit_html = @response.body[%r{<summary>Audit</summary>.*?</details>}m]
    assert_not_nil audit_html
    assert_no_match "Queue transition check", audit_html
    assert_no_match %r{\|\s*</p>}m, audit_html
    assert_equal 0, @response.body.scan("Queue transition check").size
  end

  test "transition detail suppresses empty operator context status and actions" do
    website = create_shadow_website(name: "Context detail", seedurl: "context-detail")
    create_cache_for(website, url: "https://context-detail.example/event")

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_no_match 'data-context-domain="status"', @response.body
    assert_no_match 'data-context-domain="actions"', @response.body
  end

  test "shadow report detail keeps cache links in diagnostics and rollout events in audit" do
    website = create_shadow_website(name: "IA detail", seedurl: "ia-detail")
    url = "https://ia-detail.example/event"
    create_cache_for(website, url: url)
    website.rollout_events.create!(from_mode: "legacy", to_mode: "shadow", reason: "test", readiness_snapshot: { warnings: ["manual review"] })

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_match %r{<summary>Audit</summary>.*Cache links:}m, @response.body
    assert_match %r{<summary>Audit</summary>.*Recent rollout events}m, @response.body
  end

  test "shadow report detail explains export generation failures and rdf diff counts" do
    website = create_shadow_website(name: "Export detail", seedurl: "export-detail")
    url = "https://export-detail.example/event"
    create_cache_for(
      website,
      url: url,
      signals: { "transport_success" => true, "content_success" => true }
    )

    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "statement_delta",
      status: "checked",
      statement_count_delta_acceptable: true,
      checked_at: 1.hour.ago
    )

    website.transition_evidences.create!(
      id: next_id,
      url: url,
      check_kind: "export_diff",
      status: "failed",
      export_diff_status: "failed",
      rdf_added_count: 2,
      rdf_removed_count: 1,
      checked_at: 1.hour.ago,
      details: { reason: "export_generation_failed" }
    )

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_match "Export could not be generated.", @response.body
    assert_match "RDF added: 2", @response.body
    assert_match "RDF removed: 1", @response.body
  end

  test "active transition report detail shows rollback guidance without fetching" do
    website = create_regular_website(name: "Active detail", seedurl: "active-detail", mode: "active")

    assert_read_only_page_does_not_fetch

    publish_transition_fixture(website, defaults: { "fetch_parity" => { status: "checked" } }) if website.transition_evidences.where(transition_run_id: nil).exists?
    get distillator_shadow_report_site_path(website)

    assert_response :success
    assert_match "Rollback path", @response.body
    assert_match "Set rollout mode to Legacy in website options.", @response.body
    assert_match "Wringer becomes production backend.", @response.body
    assert_match "Condenser cache remains available for inspection.", @response.body
  end

  test "shadow report filters to la vitrine cohort and other cohort classes" do
    lavitrine = create_shadow_website(name: "Hector Charland", seedurl: "hector-charland-com")
    other = create_shadow_website(name: "Outside cohort", seedurl: "outside-cohort")

    create_cache_for(
      lavitrine,
      url: "https://hector-charland-com.example/event",
      signals: {
        "transport_success" => true,
        "content_success" => true,
        "representative_urls_checked" => true,
        "statement_count_delta_acceptable" => true
      }
    )
    create_cache_for(
      other,
      url: "https://outside-cohort.example/event",
      signals: {
        "transport_success" => true,
        "content_success" => true
      }
    )

    get distillator_shadow_report_path, params: { cohort: "lavitrine_pipeline" }

    assert_response :success
    assert_match "Hector Charland", @response.body
    assert_no_match "Outside cohort", @response.body

    get distillator_shadow_report_path, params: { cohort: "other" }

    assert_response :success
    assert_match "Outside cohort", @response.body
    assert_no_match "Hector Charland", @response.body
  end

  test "shadow report does not mutate rollout mode" do
    website = create_shadow_website(name: "No mutation", seedurl: "no-mutation")

    get distillator_shadow_report_path

    assert_response :success
    assert_equal "shadow", website.reload.distillator_mode
  end

  test "transition report row includes options link and priority subset card" do
    website = create_shadow_website(name: "Priority shadow", seedurl: "hector-charland-com")
    create_cache_for(website, url: "https://hector-charland-com.example/event")

    get distillator_shadow_report_path

    assert_response :success
    assert_match "Priority sites", @response.body
    assert_select 'nav[data-section-tabs="transition"] a[href=?]', options_path(tab: "transition"), text: "Transition settings"
    assert_match "Latest report", @response.body
    assert_no_match "Compare Condenser vs Wringer", @response.body
    assert_no_match "Open active cache", @response.body
  end

  test "shadow report shows staging warning and invalid on staging filter" do
    ENV["DISTILLATOR_RUNTIME"] = "staging"
    create_regular_website(name: "Legacy staging report", seedurl: "legacy-staging-report", mode: "legacy")
    create_regular_website(name: "Shadow staging report", seedurl: "shadow-staging-report", mode: "shadow")

    get distillator_shadow_report_path

    assert_response :success
    assert_includes @response.body, "Staging requires every website to be Shadow or Active."
    assert_includes @response.body, "Invalid on staging"
  ensure
    ENV["DISTILLATOR_RUNTIME"] = nil
  end

  test "shadow report filters invalid on staging rows" do
    ENV["DISTILLATOR_RUNTIME"] = "staging"
    create_regular_website(name: "Legacy invalid report", seedurl: "legacy-invalid-report", mode: "legacy")
    create_regular_website(name: "Active valid report", seedurl: "active-valid-report", mode: "active")

    get distillator_shadow_report_path, params: { mode: "invalid_on_staging" }

    assert_response :success
    assert_includes @response.body, "Legacy invalid report"
    assert_not_includes @response.body, "Active valid report"
  ensure
    ENV["DISTILLATOR_RUNTIME"] = nil
  end

  test "shadow report clamps the requested limit and keeps empty state rendering" do
    101.times do |index|
      create_shadow_website(name: format("Clamp %03d", index), seedurl: "clamp-#{index}")
    end

    get distillator_shadow_report_path, params: { limit: "999", term: "not-a-real-site" }
    follow_redirect! if response.redirect?

    assert_response :success
    assert_match(/name="limit"[^>]*value="100"/, @response.body)
    assert_match "No sites found.", @response.body
  end

  test "transition report supports rollout mode filter" do
    create_shadow_website(name: "Shadow site", seedurl: "shadow-site")
    create_regular_website(name: "Active site", seedurl: "active-site", mode: "active")

    get distillator_shadow_report_path, params: { mode: "active" }

    assert_response :success
    assert_includes @response.body, 'name="mode"'
    assert_match "Active site", @response.body
    assert_no_match %r{<tbody>.*Shadow site.*</tbody>}m, @response.body
  end

  test "All rollout modes displays Legacy Shadow and Active in one filtered report" do
    %w[legacy shadow active].each do |mode|
      create_regular_website(name: "P1 all #{mode}", seedurl: "p1-all-#{mode}", mode: mode)
    end
    assert_read_only_page_does_not_fetch
    get distillator_shadow_report_path, params: { mode: "all", term: "P1 all" }
    assert_response :success
    %w[legacy shadow active].each { |mode| assert_includes response.body, "P1 all #{mode}" }
    assert_select 'select[name="mode"] option[value="all"][selected]'
    assert_includes response.body, "across every page"
  end

  private

  def completed_partial_fetch_report(backend:)
    website = create_shadow_website(name: "Fresh paired coverage #{backend}", seedurl: "fresh-paired-#{backend.downcase}")
    urls = 9.times.map { |id| "https://example.org/#{backend.downcase}/event/#{id}" }
    create_cache_for(website, url: urls.first)
    rows = urls.map { |url| { url: url, attempted_condenser_fetch: true, fetch_status: "passed", fetch_reason: "ok",
      legacy_lookup_status: "ok", comparison_status: "passed", compare_missing: { legacy: false, condenser: false } } }
    if backend == "Condenser"
      rows[2].merge!(fetch_status: "failed", fetch_reason: "cache_health_failed", condenser_error: "Service unavailable", http_response_code: 503)
    else
      rows[2].merge!(legacy_lookup_status: "unreachable", legacy_lookup_error: "Fresh Wringer timed out", comparison_status: "missing", compare_missing: { legacy: true })
    end
    scope = { representative_webpages: urls, representative_webpage_count: 9, publishable_event_page_count: 9 }
    website.transition_evidences.create!(check_kind: "fetch_parity", url: urls.first, status: "failed", checked_at: Time.current,
      details: scope.merge(fetch_basis: "fresh_both", fetch_attempted_webpage_count: 9, representative_url_results: rows, reason: backend == "Condenser" ? "cache_health_failed" : "legacy_lookup_unreachable"))
    website.transition_evidences.create!(check_kind: "statement_delta", url: urls.first, status: "pending", checked_at: Time.current,
      details: scope.merge(reason: "partial_fetch_failed_before_statement_refresh", compared_webpage_count: 8, comparison_basis: "paired_dsl",
        representative_url_statement_results: urls.each_with_index.map { |url, id| { url: url, status: id == 2 ? "blocked_by_fetch" : "passed" } }))
    website.transition_evidences.create!(check_kind: "export_diff", url: urls.first, status: "pending", checked_at: Time.current,
      details: scope.merge(reason: "partial_fetch_failed_before_export_comparison"))
    run = publish_transition_fixture(website)
    run.update_column(:check_options, { sample_mode: "all", strictness: "strict" })
    [website, run, urls[2]]
  end

  def create_shadow_website(name:, seedurl:)
    create_regular_website(name: name, seedurl: seedurl, mode: "shadow")
  end

  def create_regular_website(name:, seedurl:, mode:)
    Website.create!(
      id: next_id,
      name: name,
      seedurl: seedurl,
      graph_name: "https://#{seedurl}.example/graph",
      default_language: "en",
      distillator_mode: mode
    )
  end

  def create_cache_for(website, url:, signals: { "transport_success" => true, "content_success" => true }, primary_issue_key: nil, primary_issue_label: nil, primary_issue_severity: nil, health_status: "healthy", health_severity: "ok", redirected: false, final_url: nil, html: "<html>cached</html>", body: "<html>cached</html>")
    website.webpages.create!(
      id: next_id,
      url: url,
      language: "en",
      rdf_uri: "adr:#{website.seedurl}",
      rdfs_class: rdfs_classes(:one)
    )

    Distillator::FetchCache.create!(
      id: next_id,
      uri_key: CGI.escape(url),
      normalized_url: url,
      name: website.name,
      html: html,
      body: body,
      http_response_code: 200,
      scrape_date: 1.hour.ago,
      successful_refresh: 1.hour.ago,
      headers: {},
      signals: signals.merge(
        "primary_issue_key" => primary_issue_key,
        "primary_issue_label" => primary_issue_label,
        "primary_issue_severity" => primary_issue_severity
      ).compact,
      hints: Array(primary_issue_key).compact,
      final_url: final_url || url,
      redirect_chain: redirected ? [url, final_url || url] : [],
      redirected: redirected,
      health_status: health_status,
      health_severity: health_severity,
      primary_issue_key: primary_issue_key,
      primary_issue_label: primary_issue_label,
      primary_issue_severity: primary_issue_severity
    )
  end

  def next_id
    @next_id ||= 1_200_000_000 + ((Process.pid % 10_000) * 100_000)
    @next_id += 1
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
end
