require "test_helper"

class HealthControllerTest < ActionDispatch::IntegrationTest
  include HealthFixtures
  include ActiveJob::TestHelper
  self.fixture_table_names = []
  setup do
    build_health_site
    @page = health_event(1)
    @adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    clear_enqueued_jobs
  end
  teardown { ActiveJob::Base.queue_adapter = @adapter }

  test "Website Health displays supplemental Transition findings with separate evidence and exposure" do
    health_event(2)
    page = @page.reload
    source = @sources.fetch(@title_property)
    run = @site.transition_runs.create!(requested_at: 5.minutes.ago, completed_at: 3.minutes.ago,
      status: "completed", configuration_digest: Distillator::TransitionFingerprint.call(@site))
    run.transition_evidences.create!(website: @site, url: page.url, check_kind: "statement_delta", status: "failed",
      checked_at: run.completed_at, details: { comparison_basis: "paired_dsl", value_stage: "before_reconciliation",
        representative_webpage_count: 1, representative_webpage_ids: [page.id], representative_webpages: [page.url],
        receipt_identity_basis: "webpage_id_and_url_v1", compared_webpage_count: 1,
        representative_url_statement_results: [{ webpage_id: page.id, url: page.url, status: "failed" }],
        statement_artifacts: [{ webpage_id: page.id, webpage_url: page.url, source_id: source.id,
          property_id: source.property_id, severity: "blocker", verdict: "DIFFERENT_VALUE", legacy: "private comparison value" }] })

    assert_no_difference ["Distillator::TransitionRun.count", "Distillator::TransitionEvidence.count", "Statement.count"] do
      get website_health_path(@site)
    end
    assert_response :success
    assert_select "#health-transition-findings", count: 1 do
      assert_select "[data-transition-finding='transition_statement_value_discrepancy']", count: 1 do
        assert_select "[data-observed-webpages]", text: "1"
        assert_select "[data-potential-exposure]", text: "2"
        assert_select "[data-operational-corroboration]", text: "Unverified"
        assert_select "[data-affected-rdf-resources]", text: "Unknown"
        assert_select "a[href='#{distillator_transition_check_path(run)}']", text: /Run/
      end
    end
    refute_includes response.body, "private comparison value"
    assert_select "#website-operational-workspace [data-health-issue='transition_statement_value_discrepancy']", count: 0
    get webpage_health_path(page)
    assert_response :success
    assert_select "#health-transition-findings", count: 0
  end

  test "Website Health distinguishes unavailable Transition findings from no recorded findings" do
    get website_health_path(@site)
    assert_response :success
    assert_select "#health-transition-findings", text: /No qualified findings in the inspected Transition evidence/
    Health::TransitionFindings.expects(:call).once.raises(StandardError, "private diagnostic detail")
    get website_health_path(@site)
    assert_response :success
    assert_select "#health-transition-findings", text: /Findings unavailable/
    refute_includes response.body, "private diagnostic detail"
  end

  test "PdA Health shows the next historical action without requiring repeated ResourceList refreshes" do
    @site.update_columns(seedurl: "placedesarts-com", exclude_past_events: true)
    get website_path(@site)
    assert_response :success
    assert_select "#historical-cleanup-status.health-traffic--neutral", text: /Awaiting initial verified discovery/
    assert_select "#historical-cleanup-status a", count: 0

    # A missing schedule is actionable; an enabled schedule should not ask
    # operators to repeatedly trigger discovery just to start cleanup.
    @site.update_columns(schedule_every_days: nil, schedule_time: nil, last_refresh: nil)
    get website_path(@site)
    assert_response :success
    assert_select "#historical-cleanup-status.health-traffic--caution", text: /A verified discovery is needed/
    assert_select "#historical-cleanup-status a", text: /Inspect Event discovery/

    @site.update_columns(schedule_every_days: 1, schedule_time: Time.current, last_refresh: Time.current)
    run = health_inventory([@page.url])
    run.update!(details: run.details.merge("excluded_urls" => [@page.url],
      "historical_backlog_progress" => { "status" => "scheduled", "batch" => 1,
        "archived" => 32, "remaining_eligible" => 250 }))
    get website_path(@site)
    assert_response :success
    assert_select "#historical-cleanup-status.health-traffic--good", text: /No action required/
    assert_select "#historical-cleanup-status", text: /32/
    assert_select "#historical-cleanup-status a", count: 0

    get webpage_path(@page)
    assert_response :success
    assert_select "#historical-cleanup-status", count: 0
  end

  test "detail Health page has no self-navigation or duplicated Statement drill-down" do
    @page.statements.find_by!(source: @sources.fetch(@location_property)).update_columns(status: "missing", cache: "")
    statements = website_health_path(@site, population: "current_requirements")

    get website_health_path(@site)
    assert_response :success
    assert_select "a[href='#{website_health_path(@site)}']", count: 0
    assert_select "#website-health [data-health-issue='all_current_events_missing_location']", count: 1
    assert_select "#website-health [data-health-issue='all_current_events_missing_location'] a[href='#{statements}']", count: 1
    assert_select "#health-findings a[href='#{statements}']", count: 0
    assert_select "#website-health .health-hazard", count: 0
    assert_select "#health-findings details.health-hazard", minimum: 1

    get website_path(@site)
    assert_response :success
    assert_select "#website-health a[href='#{website_health_path(@site)}']", count: 1
    assert_select "#website-operational-workspace [data-health-issue='all_current_events_missing_location'] a[href='#{statements}']", count: 1
    assert_select "#website-health a[href='#{statements}']", count: 0
    assert_select "#website-operational-workspace [data-health-issue='all_current_events_missing_location'] a", text: "Review Events", count: 1

    get webpage_health_path(@page)
    assert_response :success
    assert_select "a[href='#{webpage_health_path(@page)}']", count: 0
    get webpage_path(@page)
    assert_response :success
    assert_select "#event-health a[href='#{webpage_health_path(@page)}']", count: 1
  end

  test "operational drill-down is visible once in the detail attention queue" do
    @page.statements.find_by!(source: @sources.fetch(@location_property)).update_columns(status: "missing", cache: "")
    statements = website_health_path(@site, population: "current_requirements")

    get website_path(@site)
    assert_response :success
    assert_select "#website-operational-workspace .health-operational-issues a[href='#{statements}']", count: 1

    get website_health_path(@site)
    assert_response :success
    assert_select "#website-health [data-health-issue='all_current_events_missing_location']", count: 1
    assert_select "#website-health .health-operational-issues a[href='#{statements}']", count: 1
    assert_select "#health-findings a[href='#{statements}']", count: 0
  end

  test "Health navigation follows the requested Website rather than sticky selection" do
    other = Website.create!(name: "Other Health source", seedurl: "other-health-source", default_language: "fr")
    cookies[:seedurl] = other.seedurl
    [website_health_path(@site), website_health_path(@site, tab: "artsdata"),
      website_health_path(@site, tab: "journal"), webpage_health_path(@page),
      website_health_path(@site, population: "current_requirements")].each do |path|
      get path
      assert_response :success
      assert_select ".condenser-header__website .condenser-header__site-name[href='#{website_path(@site)}']", text: @site.name
      assert_select ".condenser-header__website a[href='#{webpages_path(seedurl: @site.seedurl)}']", count: 1
      assert_select ".condenser-header__website a[href='#{website_path(other)}']", count: 0
      assert_select ".transition-context-card a[href='#{website_path(@site, anchor: "website-transition")}']", count: 1
    end
    get website_health_path(@site, tab: "journal", seedurl: other.seedurl)
    assert_response :success
    assert_select ".condenser-header__website .condenser-header__site-name[href='#{website_path(@site)}']", text: @site.name
  end

  test "failed collection is visible in primary operational attention before Event review" do
    health_inventory([@page.url])
    @site.resource_list_refresh_runs.create!(status: "failed", completed_at: Time.current)
    @page.statements.find_by!(source: @sources.fetch(@location_property)).update_columns(status: "missing", cache: "")
    get website_health_path(@site)
    assert_response :success
    assert_select "#website-health .health-operational-issues li:first-child[data-health-issue='latest_collection_failed'].health-traffic--danger", count: 1
    assert_select "#website-health [data-health-issue='latest_collection_failed'] a[href='#{website_path(@site, anchor: "resource-list-refresh")}']", count: 1
    assert_select "#website-health [data-health-issue='all_current_events_missing_location']", count: 1
  end

  test "journal is an explicit read-only Website perspective" do
    run = @site.resource_list_refresh_runs.create!(status: "failed", error_message: "private detail")
    assert_no_difference("HealthBaseline.count") do
      assert_no_enqueued_jobs do
        get website_health_path(@site, tab: "journal")
        assert_response :success
        assert_select "#health-operation-journal tr[data-journal-receipt='ResourceListRefreshRun'][data-receipt-id='#{run.id}']", text: /Failed/
        refute_includes response.body, "private detail"
        get website_health_path(@site, tab: "journal", format: :json)
        assert_equal run.id, response.parsed_body.dig("operation_journal", "entries", 0, "receipt_id")
        get webpage_health_path(@page, tab: "journal", format: :json)
        assert_nil response.parsed_body["operation_journal"]
      end
    end
  end

  test "HTML journal and discovery comparison do not evaluate current Health or load diagnostic payloads" do
    health_inventory([@page.url])
    run = health_inventory([])
    diagnostic = HealthDiagnosticRun.create!(website: @site, configuration_digest: "test", status: "completed",
      result: { "private_detail" => "diagnostic payload sentinel" })
    Health::Assessment.expects(:routine).never
    HealthBaseline.expects(:find_by).never
    diagnostic_sql = []
    subscriber = ->(_name, _start, _finish, _id, payload) do
      sql = payload[:sql].to_s
      diagnostic_sql << sql if sql.match?(/\ASELECT\b/i) && sql.include?('"health_diagnostic_runs"')
    end
    ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") do
      get website_health_path(@site, tab: "journal")
      assert_response :success
      assert_select "#health-operation-journal"
      assert_select "#health-operation-journal tr[data-journal-receipt='HealthDiagnosticRun'][data-receipt-id='#{diagnostic.id}']", count: 1
      assert_select "[data-health-schedule-state='active']"
      refute_includes response.body, "diagnostic payload sentinel"
      get website_health_path(@site, tab: "journal", compare_discovery: run.id)
      assert_response :success
      assert_select "#health-discovery-comparison"
    end
    assert diagnostic_sql.any?, "Expected Journal diagnostic receipt projection"
    assert diagnostic_sql.any? { |sql| sql.match?(/\ASELECT\s+COUNT\([^)]*\bid\b[^)]*\)/i) },
      "Expected an explicit scalar diagnostic receipt count"
    diagnostic_sql.each do |sql|
      projection = sql.split(/\bFROM\b/i, 2).first
      refute_match(/\*|\b(?:result|options)\b/i, projection, "Journal must not load full diagnostic records or payloads")
    end
  end

  test "delivery intervals default to open receipts and keep raw receipt view and original links" do
    older = @site.resource_list_refresh_runs.create!(status: "failed", updated_at: 2.hours.ago)
    success = Message.create!(artifact: @site.seedurl, message: 'Artsdata import result: {:code=>204}', created_at: 1.hour.ago)
    late = Message.create!(artifact: @site.seedurl, message: 'Artsdata post import SPARQLs result: {:code=>204, :msg=>"Failed SPARQLs: "}')
    Health::Assessment.expects(:routine).never
    assert_no_enqueued_jobs do
      get website_health_path(@site, tab: "journal")
      assert_response :success
      assert_select "#health-delivery-intervals [data-delivery-interval='open'] [aria-current='true']"
      assert_select "#health-operation-journal [data-receipt-id='#{late.id}'] a[href='#{message_path(late)}']", text: "Original Message"
      assert_select "#health-operation-journal [data-receipt-id='#{late.id}']", text: /dataset lineage unverified/
      assert_select "#health-operation-journal [data-journal-receipt='ResourceListRefreshRun']", count: 0
      get website_health_path(@site, tab: "journal", delivery_interval: success.id)
      assert_response :success
      assert_select "#health-operation-journal [data-journal-receipt='ResourceListRefreshRun'][data-receipt-id='#{older.id}']", count: 1
      assert_select "#health-operation-journal [data-journal-receipt='Message'][data-receipt-id='#{success.id}']", count: 1
      get website_health_path(@site, tab: "journal", journal_view: "receipts")
      assert_response :success
      assert_select "#health-delivery-intervals", count: 0
      assert_select "#health-operation-journal [data-journal-receipt='Message']", count: 2
      get website_health_path(@site, tab: "journal", delivery_interval: late.id)
      assert_response :success
      assert_select "#health-delivery-intervals [role='alert']", text: /not a recorded successful import/
      assert_select "#health-operation-journal", count: 0
    end
  end

  test "Artsdata HTML retains inventory assessment but does not load unused diagnostic payloads" do
    HealthDiagnosticRun.expects(:for_scope).never
    get website_health_path(@site, tab: "artsdata")
    assert_response :success
    assert_select "#health-artsdata-report"
  end

  test "schedule status remains visible across Health perspectives without new operations" do
    @site.update_columns(schedule_every_days: 0)
    assert_no_enqueued_jobs do
      get website_path(@site)
      assert_response :success
      assert_select "#website-health [data-health-schedule-state='inactive']", text: /No refresh schedule/
      %w[journal artsdata condenser].each do |tab|
        get website_health_path(@site, tab: tab)
        assert_response :success
        assert_select "[data-health-schedule-state='inactive']", count: 1
      end
      get website_health_path(@site, format: :json)
      assert_equal false, response.parsed_body.dig("assessment", "schedule_observation", "automatic_monitoring_eligible")
    end
  end

  test "discovery comparison is an explicit scoped journal drill-down" do
    first = health_inventory([@page.url])
    last = health_inventory([])
    assert_no_enqueued_jobs do
      get website_health_path(@site, tab: "journal")
      assert_response :success
      assert_select "#health-operation-journal a", text: "Compare with previous run", count: 2
      get website_health_path(@site, tab: "journal", compare_discovery: last.id, density: "tight")
      assert_response :success
      assert_select "#health-discovery-comparison table.cache-table-compact"
      assert_select "#health-discovery-comparison", text: /Membership differences unverified/
      get website_health_path(@site, tab: "journal", compare_discovery: last.id, format: :json)
      assert_equal first.id, response.parsed_body.dig("discovery_comparison", "before", "run_id")
      assert_equal 0, response.parsed_body.dig("discovery_comparison", "after", "captured_candidate_entries")
      get webpage_health_path(@page, tab: "journal", compare_discovery: last.id, format: :json)
      assert_nil response.parsed_body["discovery_comparison"]
    end
  end

  test "journal uses harmonized filters sortable headers and compact table styling" do
    failed = @site.resource_list_refresh_runs.create!(status: "failed")
    @site.resource_list_refresh_runs.create!(status: "imported")
    filters = { tab: "journal", category: "discovery", status: "attention", from: Time.zone.today.iso8601, density: "tight", sort: "status", direction: "asc" }
    get website_health_path(@site, **filters)
    assert_response :success
    assert_select "#health-journal-filters select[name='category'] option[selected][value='discovery']"
    assert_select "#health-journal-filters select[name='status'] option[selected][value='attention']"
    assert_select "#health-operation-journal table.cache-table.cache-table-compact tbody tr", count: 1
    assert_select "#health-operation-journal th[aria-sort='ascending'] a.is-active-sort"
    get website_health_path(@site, **filters, format: :json)
    assert_equal [failed.id], response.parsed_body.dig("operation_journal", "entries").pluck("receipt_id")
    get website_health_path(@site, tab: "journal", from: "bad")
    assert_response :success
    assert_select "#health-operation-journal [role='alert']", text: /Invalid from date/
  end

  test "site and Event entry points expose the same five definitions with explicit scopes" do
    get website_path(@site)
    assert_response :success
    assert_select "#website-health [data-health-dimension]", count: 5
    assert_select "#website-health", text: /Expected source inventory is unverified/
    get webpage_path(@page)
    assert_response :success
    assert_select "#event-health", text: /not a site-wide verdict/
    get website_health_path(@site, format: :json)
    assert_response :success
    data = response.parsed_body.fetch("assessment")
    assert_equal "website", data["scope"]
    assert_equal 5, data["dimensions"].size
    assert_equal "not_independently_checked", data.dig("confidence", "semantic_accuracy")
    get webpage_health_path(@page, format: :json)
    assert_equal "event", response.parsed_body.dig("assessment", "scope")
  end

  test "traffic lights distinguish existence validity and freshness without implying a failed site" do
    get website_path(@site)
    assert_response :success
    assert_select "#website-health .health-traffic-headline.health-traffic--caution", text: /Refresh or review recommended/
    assert_select "#website-health [data-health-signal='existence'].health-traffic--caution", count: 1
    assert_select "#website-health [data-health-signal='validity'].health-traffic--good", text: /1\/1 current Events/
    assert_select "#website-health [data-health-signal='freshness'].health-traffic--good", count: 1
    assert_select "#website-health .health-traffic--danger", count: 0
    assert_select "#website-health .health-evidence-details:not([open]) [data-health-dimension]", count: 5
  end

  test "valid saved Events do not produce a positive overall Website Health verdict" do
    @site.webpages.create!(url: "https://example.org/fr/events", language: "fr",
      rdf_uri: "footlight:health-source_list", rdfs_class: RdfsClass.find_or_create_by!(name: "ResourceList"))
    get website_path(@site)
    assert_response :success
    assert_select "#website-health .health-traffic-headline.health-traffic--neutral", text: /Overall Health not established/
    assert_select "#website-health [data-health-signal='validity'].health-traffic--good", text: /1\/1 current Events/
  end

  test "Website Health displays temporal assessment coverage without inferring historical exclusions" do
    @page.statements.find_by!(source: @sources.fetch(@date_property)).update_columns(status: "missing", cache: "")
    health_event(2, dates: false)
    get website_health_path(@site)
    assert_response :success
    assert_select "[data-temporal-assessment-coverage]", text: /0\/2.*None can be temporally classified.*2 no usable saved Dates/m
    assert_empty @site.resource_list_exclusions
    get website_health_path(@site, format: :json)
    assert_equal 0, response.parsed_body.dig("assessment", "measurements", "events.temporal_resolution", "numerator")
    assert_equal 2, response.parsed_body.dig("assessment", "measurements", "events.temporal_resolution", "denominator")
  end

  test "Health summary and detail explain numeric evidence scopes on hover" do
    list_class = RdfsClass.find_or_create_by!(name: "ResourceList")
    @site.webpages.create!(url: "https://example.org/fr/events", language: "fr",
      rdf_uri: "footlight:health-source_list", rdfs_class: list_class)
    health_inventory([@page.url])

    get website_path(@site)
    assert_response :success
    assert_select "#website-health [data-health-signal='existence'] .website-metric-hint[title*='eligible configured source URLs']", text: "1/1"
    assert_select "#website-health [data-health-signal='validity'] .website-metric-hint[title*='current identity-resolved']", text: "1/1"
    assert_select "#website-health .health-evidence .website-metric-hint[title*='pending']", minimum: 1
    assert_select "#website-health [data-health-dimension='coverage'] .website-metric-hint[title*='ResourceList']", minimum: 1
    assert_select "#website-health [data-health-dimension='correctness'] .website-metric-hint[title*='publisher certification']", count: 1

    get website_health_path(@site)
    assert_response :success
    assert_select "#health-pipeline .health-pipeline-check .website-metric-hint[tabindex='0']", text: "1/1 current Events ready"
    assert_select "#website-health [data-health-signal='validity']", count: 0
    assert_select "#website-health .health-evidence .website-metric-hint[title*='Saved Event webpages examined']", minimum: 1
  end

  test "confirmed RDF identity collision outranks missing ResourceList caution" do
    health_event(2, language: "fr", rdf_uri: @page.rdf_uri)
    report = Health::Assessment.call(website: @site)
    assert report[:findings].any? { |finding| finding[:dimension] == "consistency" && finding[:sign] == "stop" }
    assert report[:operational_issues].any? { |issue| issue[:code] == "missing_resource_list_language" && issue[:state] == "caution" }

    get website_path(@site)
    assert_response :success
    assert_select "#website-health .health-traffic-headline.health-traffic--danger", text: /Recorded serious problems need attention/
    assert_select "#website-operational-workspace [data-health-issue='missing_resource_list_language'].health-traffic--caution"
    assert_select "#website-health .health-hazard--stop", count: 1
  end

  test "traffic light shows missing required location while retaining separately unknown existence" do
    @page.statements.find_by!(source: @sources.fetch(@location_property)).update_columns(status: "missing", cache: "")
    get website_path(@site)
    assert_response :success
    assert_select "#website-health [data-health-signal='existence'].health-traffic--caution"
    assert_select "#website-health [data-health-signal='validity'].health-traffic--danger", text: /0\/1 current Events/
    assert_select "#website-health [data-health-signal='freshness'].health-traffic--good"
  end

  test "traffic light displays saved EN FR identities without claiming independent Date parity" do
    en = health_event(2, language: "en", rdf_uri: @page.rdf_uri)
    # Distinct language-qualified Sources make each bilingual field unambiguous.
    # Reusing the neutral-language Source for both pages is a real
    # publishability conflict, not a reason to downgrade the validity check.
    en.statements.includes(source: :property).each do |statement|
      source = @site.sources.create!(property: statement.source.property, selected: true,
        language: "en", algorithm_value: "manual=unused")
      statement.update!(source: source)
    end

    assessment = Health::Assessment.call(website: @site)
    assert_equal 1, assessment.dig(:dimensions, "correctness", :metrics, :publishable_requirements_met)
    assert_equal 1, assessment.dig(:dimensions, "consistency", :metrics, :bilingual_current_identities_paired)
    get website_path(@site)
    assert_response :success
    assert_select "#website-health .health-evidence", text: /1 current pairs/
    assert_select "#website-health .health-evidence", text: /Independent Date parity is a separate verification/
    assert_select "#website-health [data-health-signal='validity'].health-traffic--good"
  end

  test "paired RDF identity does not mask duplicate language-neutral selected fields" do
    health_event(2, language: "en", rdf_uri: @page.rdf_uri)
    assessment = Health::Assessment.call(website: @site)
    assert_equal 1, assessment.dig(:dimensions, "consistency", :metrics, :bilingual_current_identities_paired)
    assert_equal 0, assessment.dig(:dimensions, "correctness", :metrics, :publishable_requirements_met)

    get website_path(@site)
    assert_response :success
    assert_select "#website-health [data-health-signal='validity'].health-traffic--danger",
      text: /0\/1 current Events/
  end

  test "freshness age warning does not change valid data or source existence verdict" do
    @page.statements.find_by!(source: @sources.fetch(@title_property)).update_columns(cache_refreshed: 4.days.ago)
    get website_path(@site)
    assert_response :success
    assert_select "#website-health .health-traffic-headline.health-traffic--caution"
    assert_select "#website-health [data-health-signal='freshness'].health-traffic--caution", text: /1\/3 selected non-manual Statements/
    assert_select "#website-health [data-health-signal='validity'].health-traffic--good"
    assert_select "#website-health [data-health-signal='existence'].health-traffic--caution"
  end

  test "fresh configured inventory establishes existence without independently certifying validity or age" do
    @site.webpages.create!(url: "https://example.org/fr/events", language: "fr",
      rdf_uri: "footlight:health-source_list", rdfs_class: RdfsClass.find_or_create_by!(name: "ResourceList"))
    health_inventory([@page.url])
    get website_path(@site)
    assert_response :success
    assert_select "#website-health [data-health-signal='existence'].health-traffic--good", text: /1\/1 expected source URLs/
    assert_select "#website-health [data-health-signal='validity'].health-traffic--good"
    assert_select "#website-health [data-health-signal='freshness'].health-traffic--good"
  end

  test "unverified inventory is grey while a known overdue schedule remains orange" do
    list_class = RdfsClass.find_or_create_by!(name: "ResourceList")
    @site.webpages.create!(url: "https://example.org/fr/events", language: "fr",
      rdf_uri: "footlight:health-source_list", rdfs_class: list_class)
    @site.update_column(:last_refresh, 4.days.ago)
    get website_path(@site)
    assert_response :success
    assert_select "#website-health [data-health-signal='existence'].health-traffic--neutral"
    assert_select "#website-health [data-health-signal='validity'].health-traffic--good"
    assert_select "#website-operational-workspace [data-health-issue='refresh_overdue'].health-traffic--caution"
    assert_select "#website-health .health-traffic-headline.health-traffic--caution"
  end

  test "missing required Location directs the next diagnostic to affected Statements" do
    @page.statements.find_by!(source: @sources.fetch(@location_property)).update_columns(status: "missing", cache: "")
    report = Health::Assessment.call(website: @site)
    assert_equal "Inspect affected Event Statements", report.dig(:next_diagnostic, :label)
    assert_equal website_health_path(@site, population: "current_requirements"), report.dig(:next_diagnostic, :path)
  end

  test "a missing ResourceList is orange even when scheduling is disabled or absent" do
    @site.update_columns(schedule_every_days: 0, schedule_time: nil, last_refresh: nil)
    get website_path(@site)
    assert_response :success
    assert_select "#website-operational-workspace [data-health-issue='missing_resource_list_language'].health-traffic--caution"
    assert_select "#website-operational-workspace [data-health-issue='refresh_overdue']", count: 0
    assert_select "#website-operational-workspace [data-health-issue='refresh_cycle_blocked']", count: 0
    assert_select "#website-health .health-traffic--danger", count: 0

    @site.update_columns(schedule_every_days: nil)
    get website_path(@site)
    assert_select "#website-operational-workspace [data-health-issue='missing_resource_list_language'].health-traffic--caution"
    assert_select "#website-operational-workspace [data-health-issue='refresh_overdue']", count: 0
  end

  test "an existing ResourceList in the default language resolves the missing-list warning" do
    list_class = RdfsClass.find_or_create_by!(name: "ResourceList")
    @site.webpages.create!(url: "https://example.org/fr/events", language: "fr",
      rdf_uri: "footlight:health-source_list", rdfs_class: list_class)
    get website_path(@site)
    assert_response :success
    assert_select "#website-operational-workspace [data-health-issue='missing_resource_list_language']", count: 0
    assert_select "#website-health .health-traffic--danger", count: 0
  end

  test "Website summary ignores missing optional VirtualLocation when physical Location is usable" do
    virtual = Property.create!(rdfs_class: @event_class, label: "VirtualLocation", uri: "http://schema.org/virtualLocation")
    source = @site.sources.create!(property: virtual, selected: true, language: "", algorithm_value: "manual=unused")
    @page.statements.create!(source: source, selected_individual: true, status: "missing", cache: "")
    @site.update_column(:distillator_mode, "active")

    get website_path(@site)
    assert_response :success
    assert_select "#website-statement-attention", count: 0
    assert_select "#website-health [data-health-dimension='correctness']", text: /1\/1 assessed current/
    assert_not_includes response.body, "Selected statements on upcoming event pages:"

    report = Health::Assessment.call(website: @site)
    assert_equal 1, report.dig(:dimensions, "correctness", :metrics, :publishable_requirements_met)
    assert_empty report[:findings].select { |finding| finding[:code] == "missing_usable_location" }

    physical = @page.statements.find_by!(source: @sources.fetch(@location_property))
    physical.update_columns(cache: "", status: "missing")
    report = Health::Assessment.call(website: @site)
    assert_equal 0, report.dig(:dimensions, "correctness", :metrics, :publishable_requirements_met)
    assert report[:findings].any? { |finding| finding[:code] == "missing_usable_location" }

    title = @page.statements.find_by!(source: @sources.fetch(@title_property))
    title.update_columns(status: "problem")
    get website_path(@site)
    assert_response :success
    assert_select "#website-statement-attention", text: /1 problem/
  end

  test "POST records queued state before dispatch and GET never starts a diagnostic" do
    assert_no_difference ["HealthDiagnosticRun.count", "Statement.count", "Webpage.count"] do
      get website_health_path(@site)
      assert_response :success
    end
    assert_difference "HealthDiagnosticRun.count", 1 do
      post website_health_path(@site)
      assert_response :see_other
    end
    run = HealthDiagnosticRun.last
    assert_equal "queued", run.status
    assert_enqueued_with(job: HealthDiagnosticJob, args: [run.id])
    follow_redirect!
    assert_select "#website-health", text: /Queued/
    HealthDiagnosticJob.perform_now(run.id)
    get website_health_path(@site, run_id: run.id)
    assert_select "#health-diagnostic-result", text: /Completed/
  end

  test "historical results are scoped and retained when a later run fails" do
    run = Health::DiagnosticRequest.call(website: @site)
    HealthDiagnosticJob.perform_now(run.id)
    latest = Health::DiagnosticRequest.call(website: @site)
    latest.update!(status: "failed", error_code: "assessment_unavailable", completed_at: Time.current)
    get website_health_path(@site, format: :json)
    assert_equal "failed", response.parsed_body.dig("latest_diagnostic", "status")
    assert_equal run.id, response.parsed_body.dig("last_completed_diagnostic", "id")
    assert_raises(ActiveRecord::RecordNotFound) { get webpage_health_path(@page, run_id: run.id) }
    @sources.fetch(@date_property).update!(algorithm_value: "xpath=//time")
    get website_health_path(@site, run_id: run.id)
    assert_select "#health-diagnostic-result", text: /not comparable/
  end
  test "diagnostic creation retains CSRF protection" do
    previous = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    assert_raises(ActionController::InvalidAuthenticityToken) { post website_health_path(@site) }
    assert_equal 0, HealthDiagnosticRun.count
  ensure
    ActionController::Base.allow_forgery_protection = previous
  end

  test "the operator can retry queued work and recover a stopped worker from the same control" do
    post website_health_path(@site)
    run = HealthDiagnosticRun.last
    follow_redirect!
    assert_health_action "Retry queued diagnostic"
    assert_no_difference "HealthDiagnosticRun.count" do
      post website_health_path(@site)
    end
    run.update!(status: "running", started_at: Time.current)
    get website_health_path(@site)
    assert_health_action "Check worker and retry if interrupted"
    assert_difference "HealthDiagnosticRun.count", 1 do
      post website_health_path(@site)
    end
    assert_equal "worker_interrupted", run.reload.error_code
    assert_equal "queued", HealthDiagnosticRun.last.status
  end

  test "website detail exposes two views while Event Health stays scoped" do
    get website_health_path(@site)
    assert_response :success
    assert_select "nav.health-perspective-tabs [aria-current='page']", text: /Condenser operations/
    assert_select "#health-pipeline", count: 1
    assert_select "#health-pipeline #health-funnel .health-funnel-row", count: 4
    assert_select "#health-pipeline nav.health-type-tabs [data-resource-type='event'][aria-current='page']", count: 1
    assert_select "#website-health", count: 1
    assert_select "#health-artsdata-report", count: 0

    get website_health_path(@site, tab: "artsdata")
    assert_response :success
    assert_select "nav.health-perspective-tabs [aria-current='page']", text: /Artsdata validation/
    assert_select "#health-artsdata-report", text: /No export attempt with a recorded DataID/
    assert_select "#health-pipeline", count: 0
    assert_select "#website-health", count: 0

    get webpage_health_path(@page, tab: "artsdata")
    assert_response :success
    assert_select "#event-health", count: 1
    assert_select "nav.health-perspective-tabs", count: 0
  end

  test "Artsdata tab preserves SHACL failures alongside successful import messages" do
    Message.create!(artifact: @site.seedurl, message: "DataID created: http://example.org/export#DataId")
    Message.create!(artifact: @site.seedurl, message: "Failed SHACL with 1 violations in shapes: http://kg.artsdata.ca/shacl/LocationSh for nodes: http://kg.footlight.io/resource/problem-event")
    Message.create!(artifact: @site.seedurl, message: 'Artsdata import result: {:code=>204, :message=>""}')
    Message.create!(artifact: @site.seedurl, message: 'Artsdata post import SPARQLs result: {:code=>204, :msg=>"Successful SPARQLs: x. Failed SPARQLs: "}')
    Message.create!(artifact: "unrelated-site", message: "Failed SHACL with 900 violations")

    assert_no_difference ["Message.count", "Statement.count", "Webpage.count"] do
      get website_health_path(@site, tab: "artsdata")
      assert_response :success
    end
    assert_select "#health-artsdata-report [data-export-stage='shacl'].health-traffic--danger", text: /1 violations/
    assert_select "#health-artsdata-report [data-export-stage='shacl']", text: /LocationSh/
    assert_select "#health-artsdata-report [data-export-stage='import'].health-traffic--good", text: /204/
    assert_select "#health-artsdata-report [data-export-stage='post_import'].health-traffic--good"
    assert_select "#health-artsdata-report a[href='#{messages_path(seedurl: @site.seedurl)}']", count: 1
    assert_select "#health-artsdata-report", text: /900 violations/, count: 0
  end

  test "Artsdata tab reports older successful validation as unverified for a newer captured inventory" do
    Message.create!(artifact: @site.seedurl, message: "DataID created: http://example.org/old#DataId")
    Message.create!(artifact: @site.seedurl, message: "Passed SHACL")
    Message.create!(artifact: @site.seedurl, message: 'Artsdata import result: {:code=>204, :message=>""}')
    Message.create!(artifact: @site.seedurl, message: 'Artsdata post import SPARQLs result: {:code=>204, :msg=>"Successful SPARQLs: x. Failed SPARQLs: "}')
    travel 2.days do
      @site.webpages.create!(url: "https://example.org/fr/events", language: "fr",
        rdf_uri: "footlight:health-source_list", rdfs_class: RdfsClass.find_or_create_by!(name: "ResourceList"))
      health_inventory([@page.url])
      get website_health_path(@site, tab: "artsdata")
      assert_response :success
      assert_select "#health-artsdata-report [data-export-currency='predates_inventory']", text: /Validation of current Condenser evidence.*Unverified/m
      assert_select "#health-artsdata-report [data-export-stage='shacl'].health-traffic--good"
      assert_select "#health-artsdata-report [data-export-stage='import'].health-traffic--good"
      assert_select "#health-artsdata-report", text: /predates the verified configured ResourceList capture/
    end
  end

  test "acquisition population links enumerate failed attempts and missing capture URLs" do
    title = @page.statements.find_by!(source: @sources.fetch(@title_property))
    title.update_columns(fetch_provenance: { "attempt" => { "result" => "failed", "recorded_at" => Time.current.iso8601(6), "primary" => { "result" => "abort" } } })
    missing = "https://example.org/fr/missing"
    health_inventory([@page.url, missing])
    get website_health_path(@site)
    assert_response :success
    assert_select "[data-health-fetch-provenance] a[href='#{website_health_path(@site, population: "failed_attempts", population_type: "event")}']", text: "1"
    get website_health_path(@site, population: "failed_attempts", population_attempt: "primary_abort")
    assert_response :success
    assert_select "[data-population-count]", text: "1 Statements"
    assert_select "[data-population-statement='#{title.id}']", count: 1
    get website_health_path(@site, population: "discovery_missing")
    assert_response :success
    assert_select "[data-population-count]", text: "1 source URLs"
    assert_select "[data-population-url]", text: /not|missing/
    get webpage_health_path(@page, population: "discovery_missing")
    assert_response :bad_request
    get website_health_path(@site, population: "failed_attempts", population_attempt: "invalid")
    assert_response :bad_request
  end

  test "affected identity population is exact scoped and read only" do
    missing = health_event(2, location: false)
    sibling = health_event(3, language: "en", rdf_uri: missing.rdf_uri, location: false)
    undated = health_event(4, dates: false)
    undated.update_columns(archive_date: 1.day.ago)
    health_event(5, dates: false, pending: true)
    assert_no_difference ["Webpage.count", "Statement.count", "HealthDiagnosticRun.count", "Message.count"] do
      assert_no_enqueued_jobs do
        get website_health_path(@site, population: "current_requirements", population_field: "Location")
        assert_response :success
        assert_select "[data-population-count]", text: "1 Event identities"
        assert_select "[data-population-identity]", count: 1
        assert_select "[data-population-identity] a[href='#{webpage_path(missing)}']", count: 1
        assert_select "[data-population-identity] a[href='#{webpage_path(sibling)}']", count: 1
        assert_select "[data-population-identity] a[href='#{webpage_path(@page)}']", count: 0
        get website_health_path(@site, population: "unresolved_date_gaps")
        assert_response :success
        assert_select "[data-population-count]", text: "1 Event identities"
        assert_select "[data-population-identity] a[href='#{webpage_path(undated)}']", count: 1
        get webpage_health_path(@page, population: "current_requirements")
        assert_response :success
        assert_select "[data-population-count]", text: "0 Event identities"
      end
    end
  end

  test "affected Statement list uses canonical scope and rejects unsupported filters" do
    title = @page.statements.find_by!(source: @sources.fetch(@title_property))
    dates = @page.statements.find_by!(source: @sources.fetch(@date_property))
    title.update_columns(status: "problem", cache_refreshed: 3.days.ago)
    dates.update_columns(status: "problem", manual: true, cache_refreshed: 3.days.ago)
    get website_health_path(@site, population: "problem_status", population_source_id: title.source_id)
    assert_response :success
    assert_select "[data-population-count]", text: "1 Statements"
    assert_select "[data-population-statement='#{title.id}']", count: 1
    assert_select "[data-population-statement='#{dates.id}']", count: 0
    get website_health_path(@site, population: "source_update")
    assert_response :success
    assert_select "[data-population-count]", text: "1 Statements"
    get website_health_path(@site, population: "current_requirements", population_source_id: title.source_id)
    assert_response :bad_request
    get website_health_path(@site, population: "unknown")
    assert_response :bad_request
  end

  test "Date gaps are visible before the Event funnel even on an inactive Website" do
    @page.statements.where(source: @sources.fetch(@date_property)).delete_all
    @site.update_columns(schedule_every_days: nil)
    missing = health_event(2, dates: false)
    missing.update_columns(archive_date: 1.day.ago)
    assert_no_difference ["Webpage.count", "Statement.count", "Message.count"] do
      get website_health_path(@site)
      assert_response :success
      assert_select "#health-date-evidence [data-temporal-assessment-coverage]", text: /0\/2.*2 no usable saved Dates/m
      assert_select "#health-date-evidence [data-unresolved-date-gaps]", text: /2 unresolved-only identities need Date evidence review/
      assert_select "#health-date-evidence a[href='#{webpage_path(missing)}']", count: 1
      assert_select "#health-date-evidence details:not([open])", count: 1
      assert_select "#website-health [data-health-issue='unresolved_date_evidence']", count: 1
      assert_select "#health-pipeline [data-funnel-step='current'] .health-funnel-value", text: "0"
    end
  end

  test "primary Health shows operational attention and measured counts before lifecycle details" do
    @site.update_columns(schedule_every_days: nil)
    @page.statements.find_by!(source: @sources.fetch(@location_property)).update_columns(status: "missing", cache: "")
    health_inventory([@page.url])
    get website_health_path(@site)
    assert_response :success
    assert_select "#website-health > .health-operational-issues", count: 1
    assert_select "#website-health .health-existing-assessment:not([open]) [data-health-dimension]", count: 5
    assert_select "#website-health .health-traffic-items", count: 0
    assert_select "#website-health .health-traffic-headline", text: /Recorded serious problems need attention/
    assert_select "#health-pipeline .health-pipeline-check", text: /Required data.*0\/1 current Events ready/m
    assert_select "#health-pipeline .health-pipeline-check", text: /Freshness.*No extraction-age target/m
    assert_select "#health-pipeline .health-pipeline-check", text: /Existence.*1\/1 URLs acquired/m
    assert_operator response.body.index('id="website-health"'), :<, response.body.index('id="health-funnel"')
    assert_operator response.body.index('class="health-pipeline-checks"'), :<, response.body.index('id="health-funnel"')
  end

  test "Condenser pipeline highlights independent Date uncertainty and freshness evidence" do
    health_event(2, language: "en", rdf_uri: @page.rdf_uri)
    @site.webpages.create!(url: "https://example.org/fr/events", language: "fr",
      rdf_uri: "footlight:health-source_list", rdfs_class: RdfsClass.find_or_create_by!(name: "ResourceList"))
    health_inventory([@page.url])
    get website_health_path(@site)
    assert_response :success
    assert_select "#health-pipeline .health-pipeline-check", text: /EN\/FR Date consistency/
    assert_select "#health-pipeline .health-pipeline-check.health-traffic--neutral", text: /Unverified/
    assert_select "#health-pipeline", text: /Configured inventory observed/
    assert_select "#health-pipeline", text: /Selected Statement age threshold/
  end

  test "resource type tabs separate Event lifecycle from ResourceList output and Console records" do
    list_class = RdfsClass.find_or_create_by!(name: "ResourceList")
    place_class = RdfsClass.find_or_create_by!(name: "Place")
    org_class = RdfsClass.find_or_create_by!(name: "Organization")
    @site.webpages.create!(url: "https://example.org/fr/events", language: "fr",
      rdf_uri: "footlight:health_list_fr", rdfs_class: list_class)
    @site.webpages.create!(url: "https://example.org/en/events", language: "en",
      rdf_uri: "footlight:health_list_en", rdfs_class: list_class)
    2.times do |n|
      @site.webpages.create!(url: "footlight:place-#{n}", language: "fr",
        rdf_uri: "footlight:place-#{n}", rdfs_class: place_class)
      @site.webpages.create!(url: "footlight:organization-#{n}", language: "fr",
        rdf_uri: "footlight:organization-#{n}", rdfs_class: org_class)
    end
    en = health_event(2, language: "en", rdf_uri: @page.rdf_uri)
    # Archived webpage with no usable Dates is unresolved, not proven historical.
    old = health_event(3, dates: false)
    old.update_columns(archive_date: 1.day.ago)
    health_inventory([@page.url, en.url])

    report = Health::Assessment.call(website: @site)
    funnel = report.fetch(:pipeline)
    assert_equal 3, funnel[:total_saved_event_pages]
    assert_equal 2, funnel[:active_event_pages]
    assert_equal 1, funnel[:archived_event_pages]
    assert_equal 2, funnel[:identity_groups]
    assert_equal 1, funnel[:current_resolved_events]
    assert_equal 1, funnel[:unresolved_only_identity_groups]

    assert_no_difference ["Webpage.count", "Statement.count", "Message.count"] do
      get website_health_path(@site)
      assert_response :success
      assert_select "#health-pipeline [data-resource-type='event'][aria-current='page']", text: /Events.*3/
      assert_select "#health-pipeline [data-funnel-step='saved'] .health-funnel-value", text: "3"
      assert_select "#health-pipeline [data-event-archive-horizon]", text: /2.*in horizon.*1.*outside/m
      assert_select "#health-pipeline [data-funnel-step='identity'] .health-funnel-value", text: "2"
      assert_select "#health-pipeline [data-funnel-step='current'] .health-funnel-value", text: "1"
      assert_select "#health-pipeline [data-resource-type='place']", text: /Places.*2/
      assert_select "#health-pipeline [data-resource-type='organization']", text: /Organizations.*2/
      assert_select "#health-pipeline [data-resource-type='person']", text: /People.*0/

      get website_health_path(@site, type: "resource_list")
      assert_response :success
      assert_select "#health-pipeline [data-funnel-step='saved'] .health-funnel-value", text: "2"
      assert_select "#health-pipeline [data-funnel-handoff]", text: /eligible Event URLs/
      assert_select "#health-pipeline [data-resource-type='resource_list'][aria-current='page']"

      get website_health_path(@site, type: "place")
      assert_response :success
      assert_select "#health-pipeline [data-resource-inventory='place']", text: /2.*Saved resource webpages/m
      assert_select "#health-pipeline", text: /Place creation belongs to Console/

      get website_health_path(@site, type: "person")
      assert_response :success
      assert_select "#health-pipeline [data-resource-inventory='person'] .health-funnel-value", text: "0", minimum: 1
    end
  end


  test "future Event with expired archive-date horizon remains in current RDF identities" do
    archived_current = health_event(2)
    archived_current.update_columns(archive_date: 1.day.ago)
    report = Health::Assessment.call(website: @site)
    assert_equal 2, report.dig(:cohorts, :current_resolved_events)
    assert_equal 2, report.dig(:pipeline, :current_resolved_events)
    assert_equal 1, report.dig(:pipeline, :active_event_pages)
    assert_equal 1, report.dig(:pipeline, :archived_event_pages)
    assert_equal 1, report.dig(:pipeline, :current_with_archived_pages)
    assert_equal 1, report.dig(:pipeline, :current_only_archived_pages)
    assert_equal 2, report.dig(:pipeline, :current_requirements_met)

    get website_health_path(@site)
    assert_response :success
    assert_select "#health-pipeline [data-funnel-step='current'] .health-funnel-value", text: "2"
    assert_select "#health-pipeline [data-event-archive-disagreement]", text: /1 current Event identities/
    assert_select "#health-pipeline [data-event-archive-horizon]", text: /1.*in horizon.*1.*outside/m
  end

  test "failed attempt breakdown links webpage and Source examples without adding warning severity" do
    title = @page.statements.find_by!(source: @sources.fetch(@title_property))
    dates = @page.statements.find_by!(source: @sources.fetch(@date_property))
    location = @page.statements.find_by!(source: @sources.fetch(@location_property))
    [[title, "abort"], [dates, "ok"], [location, nil]].each do |statement, primary|
      attempt = { "result" => "failed", "recorded_at" => Time.current.iso8601(6) }
      attempt["primary"] = { "result" => primary } if primary
      statement.update_columns(fetch_provenance: { "attempt" => attempt })
    end
    get website_health_path(@site)
    assert_response :success
    assert_select "#health-pipeline details[data-health-attempt-breakdown]:not([open])", count: 1
    assert_select "[data-health-attempt-breakdown] summary", text: /1 primary retrieval aborted.*1 primary result OK.*1 other \/ unknown primary result/m
    assert_select "[data-health-attempt-breakdown] a[href='#{webpage_path(@page)}']", count: 1
    assert_select "[data-health-attempt-breakdown] a[href='#{source_path(dates.source_id)}']", count: 1
    assert_select "[data-health-attempt-breakdown] a[href='#{source_path(location.source_id)}']", count: 1
    assert_select "#health-pipeline .health-pipeline-check.health-traffic--good", text: /Required data/
  end

  test "Source timestamp and saved problem findings show bounded direct diagnostic links" do
    title = @page.statements.find_by!(source: @sources.fetch(@title_property))
    title.update_columns(cache_refreshed: 3.days.ago, status: "problem")
    get website_health_path(@site)
    assert_response :success
    assert_select "#health-pipeline [data-health-statement-group='source_update'] summary", text: /1 · 1 Sources · 1 current Event identities/
    assert_select "#health-statement-problems summary", text: /1 · 1 Sources · 1 current Event identities/
    assert_select "#health-statement-problems a[href='#{source_path(title.source_id)}']", count: 1
    assert_select "#health-statement-problems a[href='#{statement_path(title)}']", count: 1
    assert_select "#health-statement-problems[open]", count: 0
    assert_select "#website-health [data-health-issue='critical_extraction_problems']", text: /1 selected non-manual Statements.*1 current Event identities/m
    assert_select "#website-health [data-health-issue='critical_source_currency']", count: 1
    assert_select "#health-statement-problems a[href='#{website_health_path(@site, population: "critical_problem_status")}']", text: "1 Statements"
  end

  test "protected manual age is not a freshness warning and is shown separately" do
    @page.statements.find_by!(source: @sources.fetch(@title_property)).update_columns(manual: true, cache_refreshed: 4.days.ago)
    get website_health_path(@site)
    assert_response :success
    assert_select "#health-pipeline .health-pipeline-check.health-traffic--good", text: /0\/2.*selected non-manual Statements/m
    assert_select "#health-pipeline .health-pipeline-check", text: /1 protected manual Statements excluded.*1 predate Source updates/m
    assert_select "#health-pipeline .health-pipeline-check", text: /1\/3.*exceed the extraction-age limit/m, count: 0
  end

  test "overdue and stale saved extraction stays actionable even when coverage is unverified" do
    # Isolate scheduling and Source currency from missing ResourceList setup.
    # Phase II freshness-first triage: overdue processing evidence is P0
    # caution; stale required-field Statements remain a separately actionable P4.
    @site.webpages.create!(url: "https://example.org/fr/events", language: "fr",
      rdf_uri: "footlight:health-source_list", rdfs_class: RdfsClass.find_or_create_by!(name: "ResourceList"))
    @site.update_columns(last_refresh: 3.days.ago)
    @page.statements.update_all(cache_refreshed: 3.days.ago)

    report = Health::Assessment.call(website: @site)
    assert_equal "unverified", report.dig(:dimensions, "coverage", :state)
    assert_equal 3, report.dig(:dimensions, "freshness", :metrics, :extraction_age_exceeded_or_missing)
    assert_equal 3, report.dig(:dimensions, "freshness", :metrics, :source_changed_since_extraction)
    issues = report[:operational_issues]
    assert_equal ["refresh_overdue", "critical_source_currency"], issues.pluck(:code)
    assert_equal [0, 4], issues.pluck(:priority)
    assert_equal "caution", issues.first[:state]
    assert_equal website_refresh_diagnostics_path(@site), report.dig(:next_diagnostic, :path)

    get website_health_path(@site)
    assert_response :success
    assert_select "#health-pipeline .health-pipeline-check", text: /3\/3.*exceed the extraction-age limit/m
    assert_select "#health-pipeline .health-pipeline-check", text: /3.*predate their Source updates/m
    assert_select "#health-findings", text: /operational attention is required/
    assert_select "#health-findings", text: /Refresh scheduling marker is overdue/
    assert_select "#website-health [data-health-issue='critical_source_currency']", text: /3 selected non-manual Statements predate Source updates/
    assert_select "#website-health [data-health-issue='critical_source_currency'] a[href='#{website_health_path(@site, population: "critical_source_update")}']", text: "Inspect"
    assert_select "#website-health [data-health-issue='refresh_overdue']", text: /Refresh scheduling marker is overdue.*completion is not established/
    assert_select "#website-health [data-health-issue='refresh_overdue'] a[href='#{website_refresh_diagnostics_path(@site)}']", text: "Inspect"
    assert_select "#health-findings a[href='#{website_refresh_diagnostics_path(@site)}']", text: "Inspect operational issue", count: 0
    assert_select "#health-findings", text: /No detected correction is required/, count: 0
  end

  def assert_health_action(label)
    # The priority-adjustment forms are independent of diagnostic dispatch.
    # Require one diagnostic form and one enabled retry/recovery control.
    selector = "#website-health form[action='#{website_health_path(@site)}']"
    assert_select selector, count: 1
    controls = css_select("#{selector} input[type=submit], #{selector} button")
    assert_equal 1, controls.size
    assert_equal label, (controls.first["value"] || controls.first.text).strip
    assert_nil controls.first["disabled"]
  end

end
