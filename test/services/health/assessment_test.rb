require "test_helper"

class Health::AssessmentTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }
  def assess(**options) = Health::Assessment.call(website: @site, **options)

  test "Website Health exposes Transition findings with existing exposure scope without changing operational decisions" do
    page = health_event(1).reload
    health_event(2)
    source = @sources.fetch(@title_property)
    original = assess
    run = @site.transition_runs.create!(requested_at: 5.minutes.ago, completed_at: 3.minutes.ago,
      status: "completed", configuration_digest: Distillator::TransitionFingerprint.call(@site))
    run.transition_evidences.create!(website: @site, url: page.url, check_kind: "statement_delta", status: "failed",
      checked_at: run.completed_at, details: { comparison_basis: "paired_dsl", value_stage: "before_reconciliation",
        representative_webpage_count: 1, representative_webpage_ids: [page.id], representative_webpages: [page.url],
        receipt_identity_basis: "webpage_id_and_url_v1", compared_webpage_count: 1,
        representative_url_statement_results: [{ webpage_id: page.id, url: page.url, status: "failed" }],
        statement_artifacts: [{ webpage_id: page.id, webpage_url: page.url, source_id: source.id,
          property_id: source.property_id, severity: "blocker", verdict: "DIFFERENT_VALUE" }] })

    report = nil
    assert_no_difference ["Distillator::TransitionRun.count", "Distillator::TransitionEvidence.count", "Statement.count"] do
      report = assess
    end
    finding = report.fetch(:transition_findings).fetch(:findings).sole
    assert_equal run.id, finding[:run_id]
    assert_equal 2, finding.dig(:potential_exposure, :current_event_identities)
    assert_equal 1, finding[:observed_webpages]
    assert_nil finding[:priority]
    assert_nil finding[:affected_rdf_resources]
    assert_equal original[:dimensions], report[:dimensions]
    assert_equal original[:findings], report[:findings]
    assert_equal original[:operational_issues], report[:operational_issues]
    assert_equal original[:summary], report[:summary]
    assert_nil assess(webpage: page)[:transition_findings]
    assert_equal false, assess(limit: 1).dig(:transition_findings, :findings, 0, :potential_exposure, :complete_scope)
    baseline = Health::BaselinePayload.call(website: @site, assessment: report, settings: Health::BaselinePayload.settings(@site))
    refute baseline.key?(:transition_findings)
    refute baseline.fetch(:transition).key?(:statement_observation)
  end

  test "unavailable Transition findings do not suppress existing saved Health assessment" do
    health_event(1)
    expected = assess
    Health::TransitionFindings.expects(:call).once.raises(StandardError, "private diagnostic detail")
    report = assess
    assert_equal "unavailable", report.dig(:transition_findings, :state)
    assert_nil report.dig(:transition_findings, :total_findings)
    assert_equal expected[:dimensions], report[:dimensions]
    assert_equal expected[:operational_issues], report[:operational_issues]
    refute_includes report.to_json, "private diagnostic detail"
  end

  test "saved readiness alone does not establish overall health" do
    health_event(1)
    report = assess
    assert_equal "neutral", Health::AssessmentSummary.call(report.merge(operational_issues: []))[:state]
    refute report.dig(:summary, :overall_health_verified)
    assert_equal [1, 1, 1.0], report.fetch(:measurements).fetch("events.saved_requirements").values_at(:numerator, :denominator, :ratio)
  end

  test "nonempty saved population with no usable Dates has zero temporal assessment coverage" do
    health_event(1, dates: false)
    health_event(2, dates: false)
    health_event(3, dates: false, pending: true)
    report = assess
    measure = report.fetch(:measurements).fetch("events.temporal_resolution")
    assert_equal [0, 2, 0.0, "observed"], measure.values_at(:numerator, :denominator, :ratio, :state)
    assert_equal 2, measure.dig(:details, :unresolved_reasons, "no_usable_saved_dates")
    assert_equal 1, measure.dig(:details, :pending_identity_groups)
    assert_equal [0, 0, nil, "not_applicable"], report.fetch(:measurements).fetch("events.saved_requirements").values_at(:numerator, :denominator, :ratio, :state)
    assert_equal 0, report.dig(:cohorts, :confirmed_historical_resources)
  end

  test "temporal coverage distinguishes classified history listed uncertainty and partial scope" do
    health_event(1)
    old = health_event(2, dates: false)
    confirm_health_history(old)
    uncertain = health_event(3, dates: false)
    health_inventory([uncertain.url])
    report = assess
    assert_equal [2, 3, "observed"], report.fetch(:measurements).fetch("events.temporal_resolution").values_at(:numerator, :denominator, :state)
    assert_equal 1, report.dig(:cohorts, :current_with_unresolved_time)
    partial = assess(limit: 1).fetch(:measurements).fetch("events.temporal_resolution")
    assert_equal [1, 1, "partial", false], partial.values_at(:numerator, :denominator, :state, :complete_scope)
  end

  test "Date evidence gaps outside the current denominator remain visible without changing lifecycle or readiness" do
    missing = health_event(1, dates: false)
    missing.update_columns(archive_date: 1.day.ago)
    listed = health_event(2, dates: false)
    ambiguous = health_event(3)
    ambiguous.statements.find_by!(source: @sources.fetch(@date_property)).update_columns(cache: "unsupported date")
    historical = health_event(4, dates: false)
    confirm_health_history(historical)
    pending = health_event(5, dates: false, pending: true)
    health_event(6)
    health_inventory([listed.url])
    report = assess
    dates = report.fetch(:date_evidence_findings)
    assert_equal [5, 2, 3, 1, 2, 1], dates.values_at(:total_identities, :resolved_identities, :unresolved_identities,
      :pending_identity_groups, :unresolved_only_date_gaps, :current_date_gaps)
    gaps = dates.dig(:reasons, "no_usable_saved_dates")
    assert_equal [2, 1, 1, 1, 1], gaps.values_at(:identities, :current_identities, :unresolved_only_identities,
      :at_least_one_in_horizon, :exclusively_outside_horizon)
    assert_equal [listed.id, missing.id], gaps[:examples].map { |row| row[:webpage_id] }
    assert_equal [ambiguous.id], dates.dig(:reasons, "ambiguous_or_unusable_date_evidence", :examples).map { |row| row[:webpage_id] }
    assert_equal 1, report.dig(:cohorts, :confirmed_historical_resources)
    assert_equal [1, 2], report.dig(:measurements, "events.saved_requirements").values_at(:numerator, :denominator)
    issue = report[:operational_issues].find { |item| item[:code] == "unresolved_date_evidence" }
    assert_match(/2 unresolved-only Event identities/, issue.fetch(:summary))
    assert_equal "caution", issue[:state]
    refute assess(limit: 1).dig(:date_evidence_findings, :complete_scope)
  end

  test "past-only usable Dates are not a missing Date evidence review item" do
    page = health_event(1)
    page.statements.find_by!(source: @sources.fetch(@date_property)).update_columns(cache: [3.days.ago.iso8601].to_json)
    report = assess
    assert_equal 1, report.dig(:date_evidence_findings, :reasons, "saved_dates_without_confirmed_temporal_status", :identities)
    assert_equal 0, report.dig(:date_evidence_findings, :unresolved_only_date_gaps)
    refute report[:operational_issues].any? { |item| item[:code] == "unresolved_date_evidence" }
  end

  test "empty inspected population is not an established temporal success" do
    measure = assess.fetch(:measurements).fetch("events.temporal_resolution")
    assert_equal [0, 0, nil, "not_applicable"], measure.values_at(:numerator, :denominator, :ratio, :state)
  end

  test "configured capture measurement distinguishes absent evidence from verified coverage" do
    page = health_event(1)
    absent = assess.fetch(:measurements).fetch("discovery.configured_urls_acquired")
    assert_equal [nil, nil, nil, "unverified"], absent.values_at(:numerator, :denominator, :ratio, :state)
    run = health_inventory([page.url, "https://example.org/fr/missing"])
    report = assess
    measure = report.fetch(:measurements).fetch("discovery.configured_urls_acquired")
    assert_equal [1, 2, 0.5, "observed", "current"], measure.values_at(:numerator, :denominator, :ratio, :state, :currency)
    assert_equal [{ kind: "ResourceListRefreshRun", id: run.id }], measure[:evidence_refs]
    assert_equal report.dig(:dimensions, "coverage", :metrics, :inventory_observed_at).iso8601(6), measure[:observed_at]
    assert_equal "unverified", measure.dig(:details, :publisher_catalogue_completeness)
    event_report = Health::Assessment.call(website: @site, webpage: page)
    refute event_report.fetch(:measurements).key?("discovery.configured_urls_acquired")
  end

  test "stale verified captures retain counts but incompatible captures do not establish coverage" do
    page = health_event(1)
    health_inventory([page.url], age: 3.days)
    stale = assess.fetch(:measurements).fetch("discovery.configured_urls_acquired")
    assert_equal [1, 1, "observed", "stale", true], stale.values_at(:numerator, :denominator, :state, :currency, :configuration_comparable)
    @site.resource_list_refresh_runs.delete_all
    run = health_inventory([page.url], digest: "old-configuration")
    old = assess.fetch(:measurements).fetch("discovery.configured_urls_acquired")
    assert_equal [nil, nil, "unverified", "unverified", false], old.values_at(:numerator, :denominator, :state, :currency, :configuration_comparable)
    assert_equal run.id, old[:evidence_refs].first[:id]
  end

  test "configured acquisition has full URL scope without applicable past exclusions even with partial identity scope" do
    pages = 2.times.map { |i| health_event(i) }
    health_inventory(pages.map(&:url))
    report = assess(limit: 1)
    measure = report.fetch(:measurements).fetch("discovery.configured_urls_acquired")
    assert_equal [2, 2, "observed", true, 2], measure.values_at(:numerator, :denominator, :state, :complete_scope, :definition_version)
    assert_equal "partial", report.dig(:measurements, "events.saved_requirements", :state)
    assert_equal "partial", report.dig(:measurements, "extraction.outside_age_target", :state)
    assert_equal ["neutral", "neutral"], report[:traffic_signals].values_at(:validity, :freshness)
  end

  test "applicable past exclusions keep acquisition partial when Date guards are sampled" do
    health_event(1)
    old = health_event(2, dates: false)
    confirm_health_history(old)
    health_inventory([old.url])
    report = assess(limit: 1)
    measure = report.fetch(:measurements).fetch("discovery.configured_urls_acquired")
    assert_equal [0, 0, "partial", false], measure.values_at(:numerator, :denominator, :state, :complete_scope)
    refute_equal "good", report.dig(:traffic_signals, :existence)
  end

  test "zero eligible URLs and stale complete inventory cannot establish positive current acquisition" do
    list_class = RdfsClass.find_or_create_by!(name: "ResourceList")
    @site.webpages.create!(url: "https://example.org/fr/events", language: "fr",
      rdf_uri: "footlight:health-source_list", rdfs_class: list_class)
    old = health_event(1, dates: false)
    confirm_health_history(old)
    health_inventory([old.url])
    report = assess
    assert_equal [0, 0, "not_applicable"], report[:measurements]["discovery.configured_urls_acquired"].values_at(:numerator, :denominator, :state)
    assert_equal "neutral", report.dig(:traffic_signals, :existence)
    @site.resource_list_refresh_runs.delete_all
    current = health_event(2)
    health_inventory([current.url], age: 3.days)
    report = assess
    assert_equal "stale", report.dig(:measurements, "discovery.configured_urls_acquired", :currency)
    assert_equal "neutral", report.dig(:traffic_signals, :existence)
  end

  test "extraction age target and source update comparison have independent denominators" do
    page = health_event(1)
    title = page.statements.find_by!(source: @sources.fetch(@title_property))
    dates = page.statements.find_by!(source: @sources.fetch(@date_property))
    title.update_columns(cache_refreshed: 3.days.ago)
    dates.update_columns(cache_refreshed: nil)
    report = assess.fetch(:measurements)
    age = report.fetch("extraction.outside_age_target")
    changed = report.fetch("extraction.predates_source_update")
    assert_equal [2, 3, "observed"], age.values_at(:numerator, :denominator, :state)
    assert_equal [1, 2, "observed"], changed.values_at(:numerator, :denominator, :state)
    assert_equal 1, changed.dig(:details, :missing_comparison_timestamps)
    assert_nil age[:observed_at]
    @site.update_columns(schedule_every_days: nil, schedule_time: nil)
    report = assess.fetch(:measurements)
    assert_equal [nil, 3, nil, "not_applicable", false], report.fetch("extraction.outside_age_target").values_at(:numerator, :denominator, :ratio, :state, :applicable)
    assert_equal 1, report.fetch("extraction.predates_source_update")[:numerator]
  end

  test "protected manual values are excluded from automatic freshness but not saved requirements" do
    page = health_event(1)
    title = page.statements.find_by!(source: @sources.fetch(@title_property))
    dates = page.statements.find_by!(source: @sources.fetch(@date_property))
    title.update_columns(manual: true, cache_refreshed: 3.days.ago)
    dates.source.update_columns(selected: false)
    report = assess
    freshness = report.dig(:dimensions, "freshness", :metrics)
    assert_equal [2, 3, 1, 0, 0, 1], freshness.values_at(:selected_statements, :all_selected_statements,
      :manual_selected_statements, :extraction_age_exceeded_or_missing, :source_changed_since_extraction, :manual_predates_source_update)
    assert_equal [0, 2, 2], report.dig(:measurements, "extraction.outside_age_target").values_at(:numerator, :denominator, :definition_version)
    assert_equal [0, 2, 2], report.dig(:measurements, "extraction.predates_source_update").values_at(:numerator, :denominator, :definition_version)
    assert_equal "good", report.dig(:traffic_signals, :freshness)
    assert_equal 1, report.dig(:dimensions, "correctness", :metrics, :publishable_requirements_met)
    assert_equal [2, 3, 1, 0], report[:pipeline].values_at(:active_selected_statements, :active_all_selected_statements,
      :active_manual_selected_statements, :active_stale_statements)
  end

  test "all manual or foreign Source values do not manufacture a positive age observation" do
    page = health_event(1)
    page.statements.update_all(manual: true, cache_refreshed: 3.days.ago)
    foreign = Website.create!(name: "Other source owner", seedurl: "foreign-health")
    location = page.statements.find_by!(source: @sources.fetch(@location_property))
    location.source.update_columns(website_id: foreign.id)
    location.update_columns(manual: false)
    report = assess
    freshness = report.dig(:dimensions, "freshness", :metrics)
    assert_equal [0, 3, 2, 1], freshness.values_at(:selected_statements, :all_selected_statements,
      :manual_selected_statements, :other_excluded_selected_statements)
    assert_equal [0, 0, "not_applicable"], report.dig(:measurements, "extraction.outside_age_target").values_at(:numerator, :denominator, :state)
    assert_equal "neutral", report.dig(:traffic_signals, :freshness)
  end

  test "Source finding groups preserve selection scope and deduplicate current Event exposure" do
    first = health_event(1)
    second = health_event(2, language: "en", rdf_uri: first.rdf_uri)
    old = health_event(3, dates: false)
    title = @sources.fetch(@title_property)
    dates = @sources.fetch(@date_property)
    first.statements.find_by!(source: title).update_columns(cache_refreshed: 3.days.ago, status: "problem")
    second.statements.find_by!(source: title).update_columns(cache_refreshed: 3.days.ago, status: "problem")
    old.statements.find_by!(source: title).update_columns(cache_refreshed: 3.days.ago, status: "problem")
    first.statements.find_by!(source: dates).update_columns(cache_refreshed: 3.days.ago, status: "problem")
    dates.update_columns(selected: false)
    first.statements.find_by!(source: @sources.fetch(@location_property)).update_columns(manual: true, cache_refreshed: 3.days.ago, status: "problem")
    report = assess
    groups = report.fetch(:statement_findings)
    changed = groups.fetch(:source_update)
    problems = groups.fetch(:problem_status)
    assert_equal [4, 3, 2, 1, 1], changed.values_at(:statements, :webpages, :sources, :current_event_identities, :unresolved_only_event_identities)
    assert_equal report.dig(:dimensions, "freshness", :metrics, :source_changed_since_extraction), changed[:statements]
    assert_equal [3, 3, 1, 1, 1], problems.values_at(:statements, :webpages, :sources, :current_event_identities, :unresolved_only_event_identities)
    assert_equal [title.id, dates.id], changed[:source_examples].map { |group| group[:source_id] }
    assert_equal [title.id], problems[:source_examples].map { |group| group[:source_id] }
    assert_equal 3, problems[:source_examples].first[:statement_examples].size
    assert_equal [2, 1], groups.values_at(:critical_problem_status, :other_problem_status).map { |group| group[:statements] }
    assert_equal [3, 1], groups.values_at(:critical_source_update, :other_source_update).map { |group| group[:statements] }
    assert_equal [4, 2, "Statements"], report[:operational_issues].find { |issue| issue[:code] == "critical_extraction_problems" }.values_at(:priority, :affected_count, :affected_unit)
    assert_equal [5, 1], report[:operational_issues].find { |issue| issue[:code] == "selected_extraction_problems" }.values_at(:priority, :affected_count)
    assert_equal [4, 3], report[:operational_issues].find { |issue| issue[:code] == "critical_source_currency" }.values_at(:priority, :affected_count)
    refute assess(limit: 1).dig(:statement_findings, :complete_scope)
  end

  test "historical configuration and interrupted operations are site issues without pretending Event evidence failed" do
    page = health_event(1)
    @site.update_columns(exclude_past_events: true)
    report = assess
    issue = report[:operational_issues].find { |item| item[:code] == "historical_policy_not_ready" }
    assert_equal "caution", issue[:state]
    assert_match(/saved-event-lifecycle/, issue[:path])
    refute report[:findings].any? { |finding| finding[:code] == "historical_policy_not_ready" }
    run = @site.event_lifecycle_runs.create!(mode: "dry_run", status: "enqueue_failed", reference_time: Time.current,
      configuration_digest: "health-fixture", inputs: {}, counts: { "held" => 1 })
    assert assess[:operational_issues].any? { |item| item[:code] == "historical_operation_needs_review" }
    event_report = Health::Assessment.call(website: @site, webpage: page)
    assert_empty event_report[:operational_issues]
    assert_equal "enqueue_failed", run.reload.status
  end

  test "an imported missing language is a readiness issue rather than a Website rendering exception" do
    @site.update_columns(seedurl: "placedesarts-com", exclude_past_events: true)
    @sources.fetch(@date_property).update!(algorithm_value: "xpath=//time/@datetime")
    health_event(1, language: "fr")
    health_event(2, language: nil)
    readiness = EventLifecycle::Readiness.call(@site)
    refute readiness[:ready]
    assert readiness[:errors].any?
    assert assess[:operational_issues].any? { |item| item[:code] == "historical_policy_not_ready" }
  end

  test "settings and stored publishability never prove discovery or pairing was performed" do
    @site.update_columns(auto_pair_events: true)
    health_event(1)
    report = assess
    assert_equal %w[coverage correctness consistency freshness reliability], report[:dimensions].keys
    assert_equal "unverified", report.dig(:dimensions, "coverage", :state)
    assert_equal "unverified", report.dig(:dimensions, "consistency", :state)
    assert_equal false, report.dig(:confidence, :independent_inventory)
    assert_nil report.dig(:dimensions, "coverage", :metrics, :expected_source_urls)
  end

  test "operational findings preserve typed affected populations for numeric ordering" do
    health_event(1)
    health_event(2, location: false)
    health_event(3, dates: false)
    report = assess
    current = report[:operational_issues].find { |issue| issue[:code] == "individual_event_requirements" }
    dates = report[:operational_issues].find { |issue| issue[:code] == "unresolved_date_evidence" }
    assert_equal [1, "Event identities", 1], current.values_at(:affected_count, :affected_unit, :affected_webpages)
    assert_equal [1, "Event identities", 1], dates.values_at(:affected_count, :affected_unit, :affected_webpages)
  end

  test "website triage puts confirmed export failure ahead of missing ResourceList and blocked refresh" do
    health_event(1)
    cycle = @site.refresh_cycles.create!(root_url: "https://example.org", status: "failed",
      error_message: "Export requires review (Timeout::Error)")
    report = assess
    issues = report.fetch(:operational_issues)
    assert_equal ["artsdata_export_failed", "missing_resource_list_language"], issues.map { |item| item[:code] }.first(2)
    assert_equal [1, 2], issues.first(2).map { |item| item[:priority] }
    assert_equal ["danger", "caution"], issues.first(2).map { |item| item[:state] }
    assert_equal cycle.id, @site.refresh_cycles.last.id
  end

  test "zero or missing schedule does not create refresh failure and absent ResourceList remains orange" do
    health_event(1)
    [0, nil].each do |schedule|
      @site.update_columns(schedule_every_days: schedule, schedule_time: nil, last_refresh: nil)
      issues = assess.fetch(:operational_issues)
      assert_equal "caution", issues.find { |item| item[:code] == "missing_resource_list_language" }[:state]
      assert issues.none? { |item| item[:code].in?(%w[refresh_overdue refresh_cycle_blocked]) }
    end
  end

  test "a required field missing on all current Events outranks an individual Statement error" do
    page = health_event(1)
    page.statements.find_by!(source: @sources.fetch(@title_property)).update_columns(status: "problem", cache: "")
    issues = assess.fetch(:operational_issues)
    assert_equal "danger", issues.find { |item| item[:code] == "all_current_events_missing_title" }[:state]
    assert_operator issues.index { |item| item[:code] == "all_current_events_missing_title" }, :<,
      issues.index { |item| item[:code] == "critical_extraction_problems" }
  end

  test "configured bilingual mode reports only the missing language as orange" do
    health_event(1)
    @site.update_columns(auto_pair_events: true, resource_list_refresh_plan: { "__language_mode" => "bilingual" })
    list_class = RdfsClass.find_or_create_by!(name: "ResourceList")
    @site.webpages.create!(url: "https://example.org/fr/events", language: "fr",
      rdf_uri: "footlight:health-source_list_fr", rdfs_class: list_class)
    issues = assess.fetch(:operational_issues)
    missing = issues.find { |issue| issue[:code] == "missing_resource_list_language" }
    assert_equal "caution", missing[:state]
    assert_match(/EN/, missing[:summary])
    assert_equal 2, missing[:priority]
    assert issues.none? { |issue| issue[:state] == "danger" }
  end

  test "missing source language stays orange with no Event pages and an unscheduled Website" do
    @site.update_columns(schedule_every_days: nil, schedule_time: nil, last_refresh: nil)
    issue = assess.fetch(:operational_issues).find { |item| item[:code] == "missing_resource_list_language" }
    assert_equal ["caution", 2], issue.values_at(:state, :priority)
  end

  test "confirmed historical undated records do not dominate current requirements" do
    current = health_event(1)
    old = 100.times.map { |i| health_event(i + 10, dates: false, location: false) }
    old.each { |page| confirm_health_history(page) }
    health_inventory([current.url] + old.map(&:url))
    report = assess
    assert_equal 1, report.dig(:cohorts, :current_resolved_events)
    assert_equal 100, report.dig(:cohorts, :confirmed_historical_resources)
    assert_equal 1, report.dig(:dimensions, "coverage", :metrics, :expected_source_urls)
    assert_equal 1, report.dig(:dimensions, "correctness", :metrics, :publishable_requirements_met)
    assert_empty report[:findings]
  end

  test "widespread missing Dates outranks bounded missing Location without changing publishing rules" do
    pages = 100.times.map { |i| health_event(i, dates: i >= 50, location: i >= 2) }
    health_inventory(pages.map(&:url))
    report = assess
    date_issue = report[:findings].find { |finding| finding[:code] == "missing_usable_dates" }
    location_issue = report[:findings].find { |finding| finding[:code] == "missing_usable_location" }
    assert_equal [50, 100, "danger"], date_issue.values_at(:affected, :denominator, :sign)
    assert_equal [2, 100, "caution"], location_issue.values_at(:affected, :denominator, :sign)
    assert_nil date_issue[:likelihood]
    assert_equal "observed_prevalence", date_issue[:exposure_kind]
    assert_equal 50, report.dig(:cohorts, :current_with_unresolved_time)
    assert_empty @site.resource_list_exclusions
  end

  test "coverage finds missing acquisition even when all stored Events satisfy requirements" do
    page = health_event(1)
    health_inventory([page.url, "https://example.org/fr/missing"])
    report = assess
    assert_equal 1, report.dig(:dimensions, "correctness", :metrics, :publishable_requirements_met)
    assert_equal [2, 1, 1], report.dig(:dimensions, "coverage", :metrics).values_at(:expected_source_urls, :acquired_source_urls, :missing_source_urls)
    assert_equal "danger", report.dig(:dimensions, "coverage", :state)
  end

  test "missing Dates and identical archive timestamps cannot prove historical status" do
    a = health_event(1, dates: false)
    b = health_event(2, dates: false)
    [a, b].each { |page| page.update_columns(archive_date: 1.year.ago) }
    report = assess
    assert_equal 0, report.dig(:cohorts, :confirmed_historical_resources)
    assert_equal 2, report.dig(:cohorts, :temporally_unresolved_resources)
    health_inventory([a.url, b.url])
    assert_equal 2, assess.dig(:cohorts, :current_resolved_events)
    assert_equal 2, assess.dig(:dimensions, "correctness", :metrics, :assessed_current_resolved_events)
  end

  test "bilingual pages count as one Event and page scope includes siblings only" do
    fr = health_event(1)
    en = health_event(2, language: "en", rdf_uri: fr.rdf_uri)
    health_event(3)
    health_inventory([fr.url, en.url])
    report = assess(webpage: fr)
    assert_equal "event", report[:scope]
    assert_equal 1, report.dig(:cohorts, :current_resolved_events)
    assert_equal 2, report.dig(:confidence, :scope_webpages)
    assert_equal 1, report.dig(:dimensions, "consistency", :metrics, :bilingual_identities_compared)
  end

  test "a single identity integrity conflict cannot be diluted by a large inventory" do
    page = health_event(1)
    health_event(2, rdf_uri: page.rdf_uri)
    health_inventory([page.url])
    report = assess
    assert_equal "stop", report[:highest_hazard]
    assert report[:findings].any? { |finding| finding[:code].start_with?("duplicate_identity") && finding[:sign] == "stop" }
    assert_equal page.rdf_uri, page.reload.rdf_uri
  end

  test "failure after success retains source evidence and reports both outcomes" do
    page = health_event(1)
    good = health_inventory([page.url])
    failed = @site.resource_list_refresh_runs.create!(status: "failed", completed_at: Time.current)
    report = assess
    assert_equal 1, report.dig(:dimensions, "coverage", :metrics, :expected_source_urls)
    assert_equal failed.id, report.dig(:dimensions, "reliability", :metrics, :latest_attempt_id)
    assert_equal good.id, report.dig(:dimensions, "reliability", :metrics, :last_success_id)
    assert_equal "danger", report.dig(:dimensions, "reliability", :state)
  end

  test "old configuration and partial samples remain unverified rather than healthy" do
    pages = 10.times.map { |i| health_event(i) }
    health_inventory(pages.map(&:url), digest: "old-configuration")
    report = assess(limit: 5)
    assert_equal [5, 10, false], report[:confidence].values_at(:inspected_webpages, :scope_webpages, :complete_sample)
    assert_equal false, report.dig(:dimensions, "coverage", :metrics, :configuration_comparable)
    assert_equal "unverified", report.dig(:dimensions, "freshness", :state)
    assert_equal "unverified", report.dig(:dimensions, "correctness", :state)
  end

  test "future Dates override a past receipt and a QA copy has no publishing obligation" do
    page = health_event(1)
    confirm_health_history(page)
    original = Website.create!(name: "Original", seedurl: "original")
    @site.update!(test_copy_of_website: original)
    # Refresh only diagnostic proof; never change archive state to manufacture history.
    @site.resource_list_exclusions.update_all(configuration_digest: ResourceLists::DiscoveryConfiguration.digest(@site))
    report = assess
    assert_equal 0, report.dig(:cohorts, :confirmed_historical_resources)
    assert_equal 1, report.dig(:cohorts, :current_resolved_events)
    assert_equal "not_applicable", report.dig(:confidence, :artsdata_delivery)
    assert report[:findings].any? { |finding| finding[:code].start_with?("past_future_conflict") }
  end
  test "age changes currency rather than declaring saved values wrong" do
    page = health_event(1)
    health_inventory([page.url], age: 3.days)
    report = assess
    assert_equal "unverified", report.dig(:dimensions, "freshness", :state)
    assert_equal 1, report.dig(:dimensions, "correctness", :metrics, :publishable_requirements_met)
    assert_equal false, report.dig(:confidence, :inventory_current)
    assert_empty report[:findings].select { |item| item[:dimension] == "correctness" }
  end

  test "a single integrity risk stays Stop at very low measured prevalence" do
    result = Health::Risk.finding(code: "collision", dimension: "consistency", reason: "Potential unsafe join",
      impact: 5, affected: 1, denominator: 1_000, integrity: true)
    assert_equal "stop", result[:sign]
    assert_equal 0.001, result[:exposure]
    assert_nil result[:likelihood]
  end

  test "routine evidence failure degrades safely while strict diagnostics still fail" do
    Health::Evidence.expects(:new).twice.raises(StandardError, "private-credential")
    report = Health::Assessment.routine(website: @site)
    assert_equal ["unverified"], report[:dimensions].values.map { |item| item[:state] }.uniq
    refute_includes report.to_json, "private-credential"
    assert_nil report[:configuration_digest]
    assert_raises(StandardError) { Health::Assessment.call(website: @site) }
  end

  test "pending acquisition and historical provisional pages have separate units" do
    page = health_event(1, dates: false, location: false, pending: true)
    confirm_health_history(page)
    health_inventory([page.url])
    report = assess
    assert_equal 0, report.dig(:cohorts, :current_resolved_events)
    assert_equal 0, report.dig(:cohorts, :confirmed_historical_resources)
    assert_equal 1, report.dig(:cohorts, :confirmed_historical_candidate_pages)
    assert_empty report[:findings]
  end

  test "individually reviewed future Dates remain authoritative when the Source default is off" do
    page = health_event(1)
    date = page.statements.find_by!(source: @sources.fetch(@date_property))
    date.update!(manual: true)
    @sources.fetch(@date_property).update!(selected: false)
    confirm_health_history(page)
    health_inventory([page.url])
    before = date.reload.attributes
    report = assess
    assert_equal 1, report.dig(:cohorts, :current_resolved_events)
    assert_equal 0, report.dig(:cohorts, :confirmed_historical_resources)
    assert_equal 1, report.dig(:dimensions, "coverage", :metrics, :expected_source_urls)
    assert_equal before, date.reload.attributes
  end

  test "pending-page prevalence never mixes webpage and resolved Event denominators" do
    fr = health_event(1)
    en = health_event(2, language: "en", rdf_uri: fr.rdf_uri)
    pending = health_event(3, language: "en", dates: false, pending: true)
    health_inventory([fr.url, en.url, pending.url])
    item = assess[:findings].find { |finding| finding[:code] == "identity_pending" }
    assert_equal [1, 3, "webpages"], item.values_at(:affected, :denominator, :unit)
    assert_in_delta 1.0 / 3, item[:exposure], 0.0001
  end

  test "unknown integrity denominators are not displayed as a ratio to zero" do
    item = Health::Risk.finding(code: "collision", dimension: "consistency", reason: "Unknown cohort",
      impact: 5, affected: 1, denominator: 0, integrity: true)
    assert_nil item[:denominator]
    assert_nil item[:exposure]
    assert_equal "stop", item[:sign]
  end

  test "a failed HTTP observation cannot certify retained source evidence as current" do
    page = health_event(1)
    run = health_inventory([page.url])
    payload = run.details.fetch("snapshot")
    payload["pages"].first["fetch"].merge!("result" => "abort", "http_status" => 404)
    payload["digest"] = ResourceLists::DiscoverySnapshot.digest_for(payload)
    run.update!(details: { snapshot: payload })
    report = assess
    assert_equal false, report.dig(:confidence, :independent_inventory)
    assert_equal "unverified", report.dig(:dimensions, "coverage", :state)
    assert_equal false, report.dig(:confidence, :inventory_current)
  end

  test "unsupported nonempty Date ranges remain unresolved instead of being hidden as historical" do
    page = health_event(1)
    page.statements.find_by!(source: @sources.fetch(@date_property)).update_columns(
      cache: '[["2026-11-01T20:00:00-05:00","2027-05-01T20:00:00-04:00"]]', status: "ok")
    confirm_health_history(page)
    health_inventory([page.url])
    report = assess
    assert_equal 0, report.dig(:cohorts, :confirmed_historical_resources)
    assert_equal 1, report.dig(:cohorts, :temporally_unresolved_resources)
    assert_equal 1, report.dig(:dimensions, "coverage", :metrics, :expected_source_urls)
  end

  test "failed independent source diagnostics retain the previous complete source population" do
    page = health_event(1)
    good = health_inventory([page.url], diagnostic: true)
    failed = ResourceListTestRun.create!(website: @site, status: "failed", completed_at: Time.current)
    report = assess
    assert_equal 1, report.dig(:dimensions, "coverage", :metrics, :expected_source_urls)
    assert_equal good.id, report.dig(:confidence, :inventory_evidence, :run_id)
    assert_equal failed.id, report.dig(:dimensions, "reliability", :metrics, :latest_source_diagnostic_id)
    assert report[:findings].any? { |finding| finding[:code] == "latest_source_diagnostic_failed" }
    assert_equal "danger", report.dig(:dimensions, "reliability", :state)
  end

  test "a future instant in another timezone overrides a misleading past receipt" do
    travel_to Time.iso8601("2026-12-02T00:30:00-05:00")
    page = health_event(1)
    page.statements.find_by!(source: @sources.fetch(@date_property)).update_columns(
      cache: '["2026-12-01T22:00:00-08:00"]', status: "ok", cache_refreshed: Time.current)
    confirm_health_history(page)
    report = assess
    assert_equal 1, report.dig(:cohorts, :current_resolved_events)
    assert_equal 0, report.dig(:cohorts, :confirmed_historical_resources)
    assert report[:findings].any? { |item| item[:code].start_with?("past_future_conflict") }
  end

  test "a confirmed ended performance today is not a future-Date contradiction" do
    travel_to Time.iso8601("2026-12-02T21:00:00-05:00")
    page = health_event(1)
    page.statements.find_by!(source: @sources.fetch(@date_property)).update_columns(
      cache: '["2026-12-02T18:00:00-05:00"]', status: "ok", cache_refreshed: Time.current)
    confirm_health_history(page)
    health_inventory([page.url])
    report = assess
    assert_equal 1, report.dig(:cohorts, :confirmed_historical_resources)
    assert_equal 0, report.dig(:cohorts, :current_resolved_events)
    assert_empty report[:findings].select { |item| item[:code].start_with?("past_future_conflict") }
  end

  test "recorded correspondence holds are visible even on already acquired established Events" do
    page = health_event(1)
    english = health_event(2, language: "en", rdf_uri: page.rdf_uri)
    run = health_inventory([page.url, english.url])
    run.update!(status: "imported_with_issues", details: run.details.merge("held_candidates" => { page.url => "Dates extraction unavailable" }))
    report = assess
    assert_equal 1, report.dig(:dimensions, "consistency", :metrics, :recorded_reconciliation_holds)
    assert_equal "unverified", report.dig(:dimensions, "consistency", :state)
    assert_equal Rails.application.routes.url_helpers.check_pairing_website_path(@site), report.dig(:next_diagnostic, :path)
    run.update!(details: run.details.merge("held_candidates" => { page.url => "Declared language alternatives conflict with this pair" }))
    assert_equal "stop", assess[:highest_hazard]
  end

  test "an unrelated Website correspondence hold does not become an Event finding" do
    page = health_event(1)
    english = health_event(2, language: "en", rdf_uri: page.rdf_uri)
    unrelated = health_event(3)
    run = health_inventory([page.url, english.url, unrelated.url])
    run.update!(status: "imported_with_issues", details: run.details.merge("held_candidates" => { unrelated.url => "Existing RDF identity conflict" }))
    assert_equal "stop", assess[:highest_hazard]
    scoped = assess(webpage: page)
    assert scoped[:findings].none? { |finding| finding[:code] == "recorded_identity_conflict" }
    assert_equal 0, scoped.dig(:dimensions, "consistency", :metrics, :recorded_reconciliation_holds)
    assert_equal "observed", scoped.dig(:dimensions, "consistency", :state)
  end


  test "Event lifecycle keeps future-dated archive-expired records current and undated history unresolved" do
    current = health_event(1)
    current.update_columns(archive_date: 1.day.ago)
    health_event(2, location: false)
    3.times do |i|
      page = health_event(10 + i, dates: false)
      page.update_columns(archive_date: 1.day.ago)
    end

    report = assess
    pipeline = report.fetch(:pipeline)
    assert pipeline[:verified]
    assert_equal 5, pipeline[:total_saved_event_pages]
    assert_equal 5, pipeline[:identity_groups]
    assert_equal 2, pipeline[:current_resolved_events]
    assert_equal 3, pipeline[:unresolved_only_identity_groups]
    assert_equal 0, pipeline[:historical_identity_groups]
    assert_equal 1, pipeline[:current_with_archived_pages]
    assert_equal 1, pipeline[:current_requirements_met]
    assert_equal 1, pipeline[:current_requirements_missing]
    assert_equal 2, report.dig(:cohorts, :current_resolved_events)
    assert_equal 3, report.dig(:cohorts, :temporally_unresolved_resources)
  end

  test "serious failed collection outranks lower-severity missing publication fields in next diagnostic" do
    page = health_event(1, location: false)
    @site.resource_list_refresh_runs.create!(status: "failed",
      completed_at: Time.current, error_message: "Independent discovery failed")
    report = assess
    assert report[:findings].any? { |finding| finding[:code] == "latest_collection_failed" && finding[:sign] == "danger" }
    assert report[:findings].any? { |finding| finding[:dimension] == "correctness" }
    assert_equal "Inspect discovery status", report.dig(:next_diagnostic, :label)
    assert_equal Rails.application.routes.url_helpers.website_path(@site, anchor: "resource-list-refresh"),
      report.dig(:next_diagnostic, :path)
    assert_equal 0, report.dig(:pipeline, :current_requirements_met)
    assert_equal 1, report.dig(:pipeline, :current_requirements_missing)
  end

  test "Event funnel explains fourteen active bilingual webpages and two archived pages without adding ResourceList URL counts" do
    urls = []
    7.times do |n|
      fr = health_event(n + 1, language: "fr")
      en = health_event(n + 1, language: "en", rdf_uri: fr.rdf_uri)
      urls.concat([fr.url, en.url])
    end
    2.times do |n|
      page = @site.webpages.create!(url: "https://example.org/fr/past-#{n}",
        language: "fr", rdf_uri: "footlight:archive-event", rdfs_class: @event_class)
      page.update_columns(archive_date: 1.day.ago)
    end
    health_inventory(urls)
    report = assess
    flow = report.fetch(:pipeline)
    assert flow[:verified]
    assert_equal 16, flow[:total_saved_event_pages]
    assert_equal 14, flow[:active_event_pages]
    assert_equal 2, flow[:archived_event_pages]
    assert_equal 14, flow[:active_with_selected_extraction]
    assert_equal 8, flow[:identity_groups] # 7 current bilingual identities + 1 unresolved archived identity
    assert_equal 7, flow[:current_resolved_events]
    assert_equal 14, flow[:source_expected_urls]
    assert_equal 14, flow[:source_acquired_urls]
    assert_equal 1, report.dig(:cohorts, :temporally_unresolved_resources)
    assert_equal 0, flow[:pending_identity_pages]
    # The fixtures reuse neutral-language Sources; they do not independently establish
    # resource-level publishability for the bilingual pairs.
    assert_equal 1, flow[:unresolved_only_identity_groups]
  end

end
