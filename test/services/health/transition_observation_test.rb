require "test_helper"

class Health::TransitionObservationTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  test "dual fresh retrieval failure is diagnostic evidence not a serving outage or parity success" do
    page = health_event(1)
    run, evidence = completed_check([row(page, native: "failed", legacy: "unreachable")])
    report = Health::Assessment.call(website: @site)
    observation = report.fetch(:transition_observation)
    assert_equal [run.id, "observed", 1, 0, 0, 0], observation.values_at(:completed_run_id, :state, :selected_webpages,
      :condenser_results_available, :wringer_results_available, :paired_results_available)
    assert_equal "unverified", observation[:current_serving_health]
    assert_equal evidence.id, observation.dig(:evidence_ref, :id)
    assert_equal true, observation[:run_scope_comparable]
    refute report[:findings].any? { |finding| finding[:code] == "source_observation_blocked" }
    assert_nil Health::Assessment.call(website: @site, webpage: page)[:transition_observation]
  end

  test "a newer failed run and changed configuration preserve prior completed asymmetric observation" do
    page = health_event(1)
    run, = completed_check([row(page, native: "failed", legacy: "ok")])
    newer = @site.transition_runs.create!(requested_at: Time.current, completed_at: Time.current,
      status: "failed", configuration_digest: "newer")
    @sources.fetch(@title_property).update!(algorithm_value: "manual=changed")
    observation = Health::TransitionObservation.call(website: @site)
    assert_equal [newer.id, "failed", run.id, false], observation.values_at(:latest_run_id, :latest_run_status, :completed_run_id, :run_scope_comparable)
    assert_equal [0, 1, 0], observation.values_at(:condenser_results_available, :wringer_results_available, :paired_results_available)
    assert_equal "unverified", observation[:current_serving_health]
  end

  test "old cached and incomplete evidence cannot establish fresh retrieval counts" do
    page = health_event(1)
    _run, evidence = completed_check([row(page)], basis: "cached")
    assert_equal "unverified", Health::TransitionObservation.call(website: @site)[:state]
    evidence.update!(details: evidence.details.merge("fetch_basis" => "fresh_both", "representative_webpage_count" => 2))
    observation = Health::TransitionObservation.call(website: @site)
    assert_equal ["unverified", 2, nil, nil], observation.values_at(:state, :selected_webpages, :condenser_results_available, :wringer_results_available)
  end

  test "duplicate historical receipt URLs cannot satisfy selected coverage even when row counts match" do
    first = health_event(1)
    second = health_event(2)
    _run, evidence = completed_check([row(first), row(first)])
    evidence.update!(details: evidence.details.merge("representative_webpages" => [first.url, second.url]))
    observation = Health::TransitionObservation.call(website: @site)

    assert_equal "unverified", observation[:state]
    assert_equal 2, observation[:selected_webpages]
    assert_nil observation[:paired_results_available]
    assert_equal "unverified", observation[:current_serving_health]
  end

  test "current receipt identity mismatch cannot establish coverage despite matching URL counts" do
    first = health_event(1)
    second = health_event(2)
    _run, evidence = completed_check([row(first).merge(webpage_id: first.id), row(second).merge(webpage_id: first.id)])
    evidence.update!(details: evidence.details.merge("receipt_identity_basis" => "webpage_id_and_url_v1",
      "representative_webpages" => [first.url, second.url], "representative_webpage_ids" => [first.id, second.id]))
    observation = Health::TransitionObservation.call(website: @site)

    assert_equal "unverified", observation[:state]
    assert_nil observation[:condenser_results_available]
    assert_nil observation[:wringer_results_available]
    assert_nil observation[:paired_results_available]
  end

  test "contradictory duplicate phase receipts cannot silently replace one another" do
    page = health_event(1)
    run, evidence = completed_check([row(page)])
    run.transition_evidences.create!(website: @site, url: page.url, check_kind: "fetch_parity",
      status: "failed", checked_at: evidence.checked_at, details: evidence.details.merge(
        "representative_url_results" => [row(page, native: "failed", legacy: "unreachable")]))
    observation = Health::TransitionObservation.call(website: @site)

    assert_equal run.id, observation[:completed_run_id]
    assert_equal "unverified", observation[:state]
    assert_nil observation[:paired_results_available]
    assert_nil observation[:evidence_ref], "Neither contradictory phase receipt is authoritative"
  end

  test "historical audits are excluded and no observation does not become zero" do
    @site.transition_runs.create!(requested_at: Time.current, completed_at: Time.current, status: "completed",
      configuration_digest: "audit", check_options: { "include_retired" => true })
    observation = Health::TransitionObservation.call(website: @site)
    assert_equal ["unverified", nil, nil], observation.values_at(:state, :latest_run_id, :selected_webpages)
  end

  test "a failed discovery attempt without a completed report retains structured diagnostic evidence" do
    page = health_event(1)
    run = @site.transition_runs.create!(requested_at: 2.minutes.ago, started_at: 2.minutes.ago,
      status: "running", configuration_digest: Distillator::TransitionFingerprint.call(@site), progress: { phase: "discovery" })
    run.fail!("Discovery failed", discovery_error: { webpage_id: page.id, reason: "missing_statement_extraction",
      next_action: "run_thorough", raw_html: "<html>not part of Health evidence</html>" })
    observation = Health::TransitionObservation.call(website: @site)

    assert_nil observation[:completed_run_id]
    assert_equal "unverified", observation[:state]
    attempt = observation.fetch(:latest_failed_attempt, {})
    assert_equal [run.id, "failed", "discovery"], attempt.values_at(:run_id, :status, :phase)
    assert_equal({ webpage_id: page.id, reason: "missing_statement_extraction", next_action: "run_thorough" },
      attempt[:discovery_error])
    assert_nil attempt[:fetch_observation]
    assert_equal "unverified", observation[:current_serving_health]
  end

  test "newer failed partial fetch evidence is separate from the older completed comparison" do
    first = health_event(1)
    second = health_event(2)
    old, = completed_check([row(first), row(second)])
    run = @site.transition_runs.create!(requested_at: 30.seconds.ago, completed_at: Time.current,
      status: "failed", configuration_digest: Distillator::TransitionFingerprint.call(@site), progress: { phase: "statements" })
    evidence = run.transition_evidences.create!(website: @site, url: first.url, check_kind: "fetch_parity",
      status: "failed", checked_at: 10.seconds.ago, details: { fetch_basis: "fresh_both", representative_webpage_count: 2,
        representative_webpages: [first.url, second.url], representative_url_results: [row(first, native: "failed", legacy: "ok").merge(
          fetch_reason: "network_failure", http_response_code: 503)] })
    observation = Health::TransitionObservation.call(website: @site)

    assert_equal old.id, observation[:completed_run_id]
    assert_equal 2, observation[:paired_results_available], "Retain the older completed observation at its own scope"
    attempt = observation.fetch(:latest_failed_attempt, {})
    assert_equal [run.id, "failed", "statements"], attempt.values_at(:run_id, :status, :phase)
    assert_equal false, attempt[:comparison_complete]
    partial = attempt.fetch(:fetch_observation, {})
    assert_equal evidence.id, partial.dig(:evidence_ref, :id)
    assert_equal "unverified", partial[:state]
    assert_equal 2, partial[:selected_webpages]
    assert_nil partial[:paired_results_available]
    assert_includes Array(partial[:issue_groups]).map { |group| group[:code] }, "network_failure"
    assert_equal "unverified", observation[:current_serving_health]
  end

  test "failed discovery blockers count distinct RDF identities rather than language representations" do
    first = health_event(1)
    second = health_event(2)
    run = @site.transition_runs.create!(requested_at: 2.minutes.ago, status: "running",
      configuration_digest: Distillator::TransitionFingerprint.call(@site), progress: { phase: "discovery" })
    run.fail!("Required fields unavailable", discovery_blockers: [
      { rdf_uri: first.rdf_uri, webpages: [{ url: first.url }, { url: "#{first.url}/fr" }],
        fields: [{ field: "Dates", reasons: ["No selected Dates statement"] }] },
      { rdf_uri: first.rdf_uri, webpages: [{ url: first.url }], fields: [{ field: "Dates", reasons: ["No selected Dates statement"] }] },
      { rdf_uri: second.rdf_uri, webpages: [{ url: second.url }], fields: [{ field: "Location", reasons: ["No selected Location statement"] }] }
    ])
    observation = Health::TransitionObservation.call(website: @site)
    attempt = observation.fetch(:latest_failed_attempt, {})
    assert_equal run.id, attempt[:run_id]
    assert_equal 2, attempt[:discovery_blocked_resource_count]
    assert_equal({ "Dates" => 1, "Location" => 1 }, attempt[:discovery_blocked_field_counts])
    assert_nil attempt[:fetch_observation]
    assert_equal "unverified", observation[:current_serving_health]
  end

  test "failed run projection does not leak future terminal outcomes or historical audits" do
    page = health_event(1)
    old, = completed_check([row(page)])
    cutoff = Time.current
    @site.transition_runs.create!(requested_at: cutoff - 30.seconds, completed_at: cutoff + 30.seconds, status: "failed",
      configuration_digest: "future", progress: { phase: "discovery", discovery_error: { reason: "missing_statement_extraction" } })
    @site.transition_runs.create!(requested_at: cutoff - 20.seconds, completed_at: cutoff - 10.seconds, status: "failed",
      configuration_digest: "audit", check_options: { include_retired: true },
      progress: { phase: "discovery", discovery_error: { reason: "pending_reconciliation" } })
    observation = Health::TransitionObservation.call(website: @site, as_of: cutoff)
    assert_equal old.id, observation[:completed_run_id]
    assert_nil observation[:latest_failed_attempt]
    assert_equal "unverified", observation[:latest_run_status]
  end

  test "ambiguous failed phase evidence is not authoritative and later receipts are excluded" do
    page = health_event(1)
    failed_at = 1.minute.ago
    run = @site.transition_runs.create!(requested_at: 3.minutes.ago, completed_at: failed_at,
      status: "failed", configuration_digest: Distillator::TransitionFingerprint.call(@site))
    records = 2.times.map do
      run.transition_evidences.create!(website: @site, url: page.url, check_kind: "fetch_parity",
        status: "checked", checked_at: failed_at - 1.second, details: { fetch_basis: "fresh_both",
          representative_webpage_count: 1, representative_url_results: [row(page)] })
    end
    run.transition_evidences.create!(website: @site, url: page.url, check_kind: "statement_delta",
      status: "checked", checked_at: failed_at + 1.second)
    attempt = Health::TransitionObservation.call(website: @site).fetch(:latest_failed_attempt)
    assert_equal({ "fetch_parity" => records.map(&:id) }, attempt[:ambiguous_phase_evidence_ids])
    assert_empty attempt[:phase_evidence]
    assert_nil attempt[:fetch_observation]
    assert_equal false, attempt[:comparison_complete]
  end

  test "a later completed check preserves the failed attempt as historical without claiming recovery" do
    page = health_event(1)
    run = @site.transition_runs.create!(requested_at: 10.minutes.ago, completed_at: 9.minutes.ago,
      status: "failed", configuration_digest: Distillator::TransitionFingerprint.call(@site),
      progress: { phase: "discovery", discovery_error: { reason: "pending_reconciliation" } })
    completed, = completed_check([row(page)])
    observation = Health::TransitionObservation.call(website: @site)
    assert_equal completed.id, observation[:completed_run_id]
    attempt = observation.fetch(:latest_failed_attempt)
    assert_equal run.id, attempt[:run_id]
    assert_equal false, attempt[:newer_than_completed]
    assert_equal false, attempt[:latest_requested_run]
    assert_equal "pending_reconciliation", attempt.dig(:discovery_error, :reason)
    assert_equal "unverified", observation[:current_serving_health]
  end

  test "failed run preserves qualified Statement artifacts despite incomplete page coverage" do
    first = health_event(1)
    second = health_event(2)
    source = @sources.fetch(@title_property)
    run = @site.transition_runs.create!(requested_at: 3.minutes.ago, completed_at: 1.minute.ago,
      status: "failed", configuration_digest: Distillator::TransitionFingerprint.call(@site), progress: { phase: "export" })
    artifact = { webpage_id: first.id, webpage_url: first.url, source_id: source.id, property_id: source.property_id,
      property_label: "Title", severity: "blocker", verdict: "DIFFERENT_VALUE", core_field: true,
      legacy: "private diagnostic value", condenser: "different diagnostic value" }
    evidence = run.transition_evidences.create!(website: @site, url: first.url, check_kind: "statement_delta",
      status: "failed", checked_at: 2.minutes.ago, details: {
        comparison_basis: "paired_dsl", value_stage: "before_reconciliation",
        representative_webpage_count: 2, representative_webpages: [first.url, second.url],
        representative_webpage_ids: [first.id, second.id], receipt_identity_basis: "webpage_id_and_url_v1",
        representative_url_statement_results: [{ webpage_id: first.id, url: first.url, status: "failed" }],
        compared_webpage_count: 1, statement_artifacts: [artifact, artifact.dup,
          artifact.merge(webpage_id: second.id), artifact.merge(verdict: "MATCH")] })
    attempt = Health::TransitionObservation.call(website: @site).fetch(:latest_failed_attempt)
    statement = attempt.fetch(:statement_observation, {})
    assert_equal evidence.id, statement.dig(:evidence_ref, :id)
    assert_equal false, statement[:receipt_coverage_complete]
    assert_nil statement[:compared_webpages]
    assert_equal "before_reconciliation", statement[:value_stage]
    group = Array(statement[:issue_groups]).sole
    assert_equal [source.id, source.property_id, "DIFFERENT_VALUE", "blocker", 1],
      group.values_at(:source_id, :property_id, :verdict, :migration_severity, :observed_webpages)
    refute_includes statement.to_json, "private diagnostic value"
    refute_includes statement.to_json, "different diagnostic value"
    assert_nil statement[:affected_rdf_resources], "No RDF identity coverage is recorded in these artifacts"
    assert_equal false, attempt[:comparison_complete]
  end

  test "optional acquisition unverified is not a confirmed Statement value discrepancy" do
    page = health_event(1)
    source = @sources.fetch(@title_property)
    run = @site.transition_runs.create!(requested_at: 3.minutes.ago, completed_at: 1.minute.ago,
      status: "failed", configuration_digest: Distillator::TransitionFingerprint.call(@site))
    run.transition_evidences.create!(website: @site, url: page.url, check_kind: "statement_delta", status: "pending",
      checked_at: 2.minutes.ago, details: { comparison_basis: "paired_dsl", value_stage: "before_reconciliation",
        representative_webpage_count: 1, representative_webpages: [page.url], representative_webpage_ids: [page.id],
        receipt_identity_basis: "webpage_id_and_url_v1", compared_webpage_count: 0,
        representative_url_statement_results: [{ webpage_id: page.id, url: page.url, status: "inconclusive" }],
        statement_artifacts: [{ webpage_id: page.id, webpage_url: page.url, source_id: source.id,
          property_id: source.property_id, severity: "unverified", verdict: "ACQUISITION_UNVERIFIED",
          acquisition_profile: "optional_rendered" }] })
    statement = Health::TransitionObservation.call(website: @site).dig(:latest_failed_attempt, :statement_observation)
    assert statement
    assert_equal 0, statement[:compared_webpages]
    group = statement.fetch(:issue_groups).sole
    assert_equal ["ACQUISITION_UNVERIFIED", "unverified", "optional_rendered", 1],
      group.values_at(:verdict, :migration_severity, :acquisition_profile, :observed_webpages)
    assert_equal false, group[:value_discrepancy_observed]
  end

  test "partial graph diff is Website evidence not individual Event verification or delivery" do
    page = health_event(1)
    run = @site.transition_runs.create!(requested_at: 3.minutes.ago, completed_at: 1.minute.ago,
      status: "failed", configuration_digest: Distillator::TransitionFingerprint.call(@site))
    evidence = run.transition_evidences.create!(website: @site, url: page.url, check_kind: "export_diff",
      status: "pending", export_diff_status: "partial", rdf_added_count: 3, rdf_removed_count: 2,
      checked_at: 2.minutes.ago, details: { graph_diff_performed: true, graph_diff_scope: "website",
        export_compared: false, webpage_export_verification: false,
        reason: "partial_fetch_failed_before_export_comparison",
        changed_literal_values: [{ actual: "private graph value" }] })
    attempt = Health::TransitionObservation.call(website: @site).fetch(:latest_failed_attempt)
    graph = attempt.fetch(:graph_observation, {})
    assert_equal evidence.id, graph.dig(:evidence_ref, :id)
    assert_equal ["website", true, 3, 2], graph.values_at(:scope, :graph_diff_performed, :rdf_added_count, :rdf_removed_count)
    assert_equal false, graph[:comparison_complete]
    assert_equal false, graph[:webpage_export_verification]
    assert_equal "unverified", graph[:delivery_state]
    refute_includes graph.to_json, "private graph value"
    assert_equal false, attempt[:comparison_complete]
  end

  test "graph generation failure does not turn absent comparison counts into zero differences" do
    page = health_event(1)
    run = @site.transition_runs.create!(requested_at: 3.minutes.ago, completed_at: 1.minute.ago,
      status: "failed", configuration_digest: Distillator::TransitionFingerprint.call(@site))
    run.transition_evidences.create!(website: @site, url: page.url, check_kind: "export_diff",
      status: "failed", export_diff_status: "failed", checked_at: 2.minutes.ago,
      details: { export_compared: false, reason: "export_generation_failed" })
    graph = Health::TransitionObservation.call(website: @site).dig(:latest_failed_attempt, :graph_observation)
    assert graph
    assert_equal "export_generation_failed", graph[:reason]
    assert_equal false, graph[:graph_diff_performed]
    assert_nil graph[:rdf_added_count]
    assert_nil graph[:rdf_removed_count]
    assert_equal "unverified", graph[:delivery_state]
  end

  test "shared extraction and linked data errors are not classified as value discrepancies" do
    page = health_event(1)
    source = @sources.fetch(@title_property)
    run = @site.transition_runs.create!(requested_at: 3.minutes.ago, completed_at: 1.minute.ago,
      status: "failed", configuration_digest: Distillator::TransitionFingerprint.call(@site))
    artifact = { webpage_id: page.id, webpage_url: page.url, source_id: source.id, property_id: source.property_id,
      verdict: "PARSE_ERROR", severity: "unverified" }
    shared = { error_type: "ArgumentError", error: "private extraction message" }
    lookup = { error_type: "LinkedDataLookupError", error: "private lookup message" }
    run.transition_evidences.create!(website: @site, url: page.url, check_kind: "statement_delta", status: "pending",
      checked_at: 2.minutes.ago, details: { comparison_basis: "paired_dsl", value_stage: "before_reconciliation",
        representative_webpage_count: 1, representative_webpages: [page.url], representative_webpage_ids: [page.id],
        receipt_identity_basis: "webpage_id_and_url_v1", compared_webpage_count: 0,
        representative_url_statement_results: [{ webpage_id: page.id, url: page.url, status: "inconclusive" }],
        statement_artifacts: [artifact.merge(legacy_error: shared, condenser_error: shared),
          artifact.merge(legacy_error: lookup)] })
    statement = Health::TransitionObservation.call(website: @site).dig(:latest_failed_attempt, :statement_observation)
    groups = statement.fetch(:issue_groups)
    assert_equal %w[reconciliation_unverified shared_extraction_failure], groups.pluck(:category).sort
    assert groups.none? { |group| group[:value_discrepancy_observed] }
    refute_includes statement.to_json, "private extraction message"
    refute_includes statement.to_json, "private lookup message"
  end

  test "ambiguous Statement phase does not suppress an independent graph generation failure" do
    page = health_event(1)
    run = @site.transition_runs.create!(requested_at: 3.minutes.ago, completed_at: 1.minute.ago,
      status: "failed", configuration_digest: Distillator::TransitionFingerprint.call(@site))
    2.times do
      run.transition_evidences.create!(website: @site, url: page.url, check_kind: "statement_delta", status: "failed",
        checked_at: 2.minutes.ago)
    end
    run.transition_evidences.create!(website: @site, url: page.url, check_kind: "export_diff", status: "failed",
      checked_at: 2.minutes.ago, rdf_added_count: 0, rdf_removed_count: 0,
      details: { export_compared: false, graph_diff_performed: false, reason: "export_generation_failed" })
    attempt = Health::TransitionObservation.call(website: @site).fetch(:latest_failed_attempt)
    assert_nil attempt[:statement_observation]
    assert_equal 2, attempt.dig(:ambiguous_phase_evidence_ids, "statement_delta").size
    graph = attempt.fetch(:graph_observation)
    assert_equal "export_generation_failed", graph[:reason]
    assert_nil graph[:rdf_added_count]
    assert_nil graph[:rdf_removed_count]
  end

  test "inventory growth does not invalidate recorded configuration and sampled page lineage" do
    page = health_event(1).reload # Dates creation updates archive_date directly in the database.
    run, evidence = completed_check([row(page).merge(webpage_id: page.id)])
    evidence.update!(details: evidence.details.merge("representative_webpages" => [page.url],
      "representative_webpage_ids" => [page.id], "receipt_identity_basis" => "webpage_id_and_url_v1",
      "candidate_webpage_count" => 4, "sample_small" => true,
      "dsl_contract_version" => Dsl::Core::AlgorithmRunner::CONTRACT_VERSION,
      "validation_coverage" => { configuration: Distillator::TransitionFingerprint.configuration(@site),
        pages: Distillator::TransitionFingerprint.event_pages([page]) }))
    before_growth = Health::TransitionObservation.call(website: @site)
    assert_equal "matching", before_growth.dig(:comparability, :sampled_page_lineage), "Persisted sample must match before inventory growth"
    health_event(2)
    observation = Health::TransitionObservation.call(website: @site)
    assert_equal run.id, observation[:completed_run_id]
    assert_equal false, observation[:run_scope_comparable], "Whole-inventory fingerprint remains the migration gate"
    lineage = observation.fetch(:comparability, {})
    assert_equal "matching", lineage[:recorded_configuration]
    assert_equal "matching", lineage[:sampled_page_lineage]
    assert_equal "matching", lineage[:dsl_contract]
    assert_equal 1, lineage[:recorded_sample_size]
    assert_equal 4, lineage[:recorded_candidate_count]
    assert_equal "sample", lineage[:coverage_scope]
    assert_equal "unverified", observation[:current_serving_health]
  end

  test "a changed sampled page is distinguishable from a changed source configuration" do
    page = health_event(1).reload # Dates creation updates archive_date directly in the database.
    _run, evidence = completed_check([row(page).merge(webpage_id: page.id)])
    evidence.update!(details: evidence.details.merge("representative_webpages" => [page.url],
      "representative_webpage_ids" => [page.id], "receipt_identity_basis" => "webpage_id_and_url_v1",
      "validation_coverage" => { configuration: Distillator::TransitionFingerprint.configuration(@site),
        pages: Distillator::TransitionFingerprint.event_pages([page]) }))
    assert_equal "matching", Health::TransitionObservation.call(website: @site).dig(:comparability, :sampled_page_lineage)
    page.update_column(:rdf_uri, "#{page.rdf_uri}-changed")
    lineage = Health::TransitionObservation.call(website: @site).fetch(:comparability, {})
    assert_equal "matching", lineage[:recorded_configuration]
    assert_equal "changed", lineage[:sampled_page_lineage]

    @sources.fetch(@title_property).update!(algorithm_value: "manual=changed")
    lineage = Health::TransitionObservation.call(website: @site).fetch(:comparability, {})
    assert_equal "changed", lineage[:recorded_configuration]
    assert_equal "changed", lineage[:sampled_page_lineage]
  end

  test "historical evidence retains age and unknown lineage even when the whole fingerprint matches" do
    page = health_event(1)
    run, evidence = completed_check([row(page)])
    cutoff = Time.current
    evidence.update!(checked_at: cutoff - 2.days)
    run.update!(requested_at: cutoff - 2.days - 5.minutes, completed_at: cutoff - 2.days + 1.minute)
    observation = Health::TransitionObservation.call(website: @site, as_of: cutoff)
    assert_equal true, observation[:run_scope_comparable]
    lineage = observation.fetch(:comparability, {})
    assert_equal "unknown", lineage[:recorded_configuration]
    assert_equal "unknown", lineage[:sampled_page_lineage]
    assert_equal "unknown", lineage[:dsl_contract]
    assert_equal 172800, lineage[:evidence_age_seconds]
    assert_equal "unknown", lineage[:coverage_scope]
    assert_equal "unverified", observation[:current_serving_health]
  end

  test "a receipt after completed run finalization cannot establish historical phase coverage" do
    page = health_event(1)
    run, evidence = completed_check([row(page)])
    evidence.update!(checked_at: run.completed_at + 1.second)
    observation = Health::TransitionObservation.call(website: @site)
    assert_equal run.id, observation[:completed_run_id]
    assert_equal "unverified", observation[:state]
    assert_nil observation[:evidence_ref]
    assert_nil observation[:paired_results_available]
  end

  test "incomplete recorded page lineage cannot certify the entire sample" do
    first = health_event(1).reload
    second = health_event(2).reload
    _run, evidence = completed_check([row(first).merge(webpage_id: first.id), row(second).merge(webpage_id: second.id)])
    evidence.update!(details: evidence.details.merge("representative_webpages" => [first.url, second.url],
      "representative_webpage_ids" => [first.id, second.id], "receipt_identity_basis" => "webpage_id_and_url_v1",
      "validation_coverage" => { configuration: Distillator::TransitionFingerprint.configuration(@site),
        pages: Distillator::TransitionFingerprint.event_pages([first]) }))
    observation = Health::TransitionObservation.call(website: @site)
    assert_equal 2, observation[:paired_results_available]
    assert_equal "matching", observation.dig(:comparability, :recorded_configuration)
    assert_equal "unknown", observation.dig(:comparability, :sampled_page_lineage)
  end

  test "failed fetch observation retains its own age and recorded lineage rather than the completed run's" do
    page = health_event(1).reload # Dates creation updates archive_date directly in the database.
    old, = completed_check([row(page)])
    cutoff = Time.current
    run = @site.transition_runs.create!(requested_at: cutoff - 30.seconds, completed_at: cutoff - 5.seconds,
      status: "failed", configuration_digest: Distillator::TransitionFingerprint.call(@site))
    run.transition_evidences.create!(website: @site, url: page.url, check_kind: "fetch_parity", status: "failed",
      checked_at: cutoff - 20.seconds, details: { fetch_basis: "fresh_both", representative_webpage_count: 1,
        representative_webpages: [page.url], representative_webpage_ids: [page.id], receipt_identity_basis: "webpage_id_and_url_v1",
        representative_url_results: [row(page, native: "failed", legacy: "ok").merge(webpage_id: page.id)],
        validation_coverage: { configuration: Distillator::TransitionFingerprint.configuration(@site),
          pages: Distillator::TransitionFingerprint.event_pages([page]) } })
    observation = Health::TransitionObservation.call(website: @site, as_of: cutoff)
    assert_equal old.id, observation[:completed_run_id]
    assert_equal "unknown", observation.dig(:comparability, :recorded_configuration)
    failed = observation.dig(:latest_failed_attempt, :fetch_observation, :comparability)
    assert_equal ["matching", "matching", 20], failed.values_at(:recorded_configuration, :sampled_page_lineage, :evidence_age_seconds)
    assert_equal "unverified", observation[:current_serving_health]
  end

  test "completed report exposes the same qualified Statement and graph observations as failed attempts" do
    page = health_event(1).reload
    source = @sources.fetch(@title_property)
    run, _fetch = completed_check([row(page).merge(webpage_id: page.id)])
    statement = run.transition_evidences.create!(website: @site, url: page.url, check_kind: "statement_delta",
      status: "failed", checked_at: run.completed_at, details: {
        comparison_basis: "paired_dsl", value_stage: "before_reconciliation", representative_webpage_count: 1,
        representative_webpages: [page.url], representative_webpage_ids: [page.id], receipt_identity_basis: "webpage_id_and_url_v1",
        compared_webpage_count: 1, representative_url_statement_results: [{ webpage_id: page.id, url: page.url, status: "failed" }],
        statement_artifacts: [{ webpage_id: page.id, webpage_url: page.url, source_id: source.id, property_id: source.property_id,
          severity: "blocker", verdict: "DIFFERENT_VALUE", legacy: "private comparison input", condenser: "different input" }] })
    graph = run.transition_evidences.create!(website: @site, url: page.url, check_kind: "export_diff", status: "failed",
      checked_at: run.completed_at, rdf_added_count: 2, rdf_removed_count: 1, details: {
        graph_diff_performed: true, graph_diff_scope: "website", export_compared: true })
    observation = Health::TransitionObservation.call(website: @site)
    assert_equal statement.id, observation.dig(:statement_observation, :evidence_ref, :id)
    assert_equal 1, observation.dig(:statement_observation, :compared_webpages)
    assert_equal "value_discrepancy", observation.dig(:statement_observation, :issue_groups).sole[:category]
    assert_equal graph.id, observation.dig(:graph_observation, :evidence_ref, :id)
    assert_equal [2, 1], observation.fetch(:graph_observation).values_at(:rdf_added_count, :rdf_removed_count)
    assert_equal "unverified", observation.dig(:graph_observation, :delivery_state)
    assert_equal "unverified", observation[:current_serving_health]
    refute_includes observation.to_json, "private comparison input"
  end

  test "duplicate completed fetch phases do not erase an independently recorded graph failure" do
    page = health_event(1)
    run, fetch = completed_check([row(page)])
    run.transition_evidences.create!(website: @site, url: page.url, check_kind: "fetch_parity",
      status: "failed", checked_at: run.completed_at, details: fetch.details)
    graph = run.transition_evidences.create!(website: @site, url: page.url, check_kind: "export_diff",
      status: "failed", checked_at: run.completed_at, details: { export_compared: false, reason: "export_generation_failed" })
    observation = Health::TransitionObservation.call(website: @site)
    assert_equal 2, observation.dig(:ambiguous_phase_evidence_ids, "fetch_parity").size
    assert_nil observation[:evidence_ref]
    assert_nil observation[:paired_results_available]
    assert_equal graph.id, observation.dig(:graph_observation, :evidence_ref, :id)
    assert_equal "export_generation_failed", observation.dig(:graph_observation, :reason)
    assert_nil observation.dig(:graph_observation, :rdf_added_count)
  end

  test "recorded eligible candidate tier is separate from overall Website candidate count" do
    page = health_event(1)
    _run, fetch = completed_check([row(page)])
    fetch.update!(details: fetch.details.merge("candidate_webpage_count" => 12,
      "selected_candidate_tier_count" => 1, "publishable_event_page_count" => 1, "sample_small" => false))
    lineage = Health::TransitionObservation.call(website: @site).fetch(:comparability)
    assert_equal 12, lineage[:recorded_candidate_count]
    assert_equal 1, lineage[:recorded_eligible_candidate_count]
    assert_equal "recorded_eligible_tier", lineage[:eligible_coverage_scope]
    assert_equal "sample", lineage[:coverage_scope], "Eligible tier coverage is not entire Website coverage"
  end

  test "qualified Statement groups retain bounded recorded identity examples without inferring RDF exposure" do
    pages = (1..12).map { |n| health_event(n).reload }
    source = @sources.fetch(@title_property)
    run = @site.transition_runs.create!(requested_at: 3.minutes.ago, completed_at: 1.minute.ago,
      status: "failed", configuration_digest: Distillator::TransitionFingerprint.call(@site))
    artifacts = pages.map do |page|
      { webpage_id: page.id, webpage_url: page.url, source_id: source.id, property_id: source.property_id,
        severity: "warning", verdict: "DIFFERENT_VALUE" }
    end
    run.transition_evidences.create!(website: @site, url: pages.first.url, check_kind: "statement_delta",
      status: "warning", checked_at: 2.minutes.ago, details: { comparison_basis: "paired_dsl",
        value_stage: "before_reconciliation", representative_webpage_count: pages.size,
        representative_webpages: pages.map(&:url), representative_webpage_ids: pages.map(&:id),
        receipt_identity_basis: "webpage_id_and_url_v1", compared_webpage_count: pages.size,
        representative_url_statement_results: pages.map { |page| { webpage_id: page.id, url: page.url, status: "warning" } },
        statement_artifacts: artifacts + [artifacts.first] })
    statement = Health::TransitionObservation.call(website: @site).dig(:latest_failed_attempt, :statement_observation)
    group = statement.fetch(:issue_groups).sole
    assert_equal 12, group[:observed_webpages]
    assert_equal pages.map(&:id).sort.first(10), group[:example_webpage_ids]
    assert_equal true, group[:identity_examples_truncated]
    assert_nil statement[:affected_rdf_resources]
  end

  test "historical URL-only Statement observations do not invent current Webpage identities" do
    page = health_event(1)
    source = @sources.fetch(@title_property)
    run, = completed_check([row(page)])
    run.transition_evidences.create!(website: @site, url: page.url, check_kind: "statement_delta",
      status: "warning", checked_at: run.completed_at, details: {
        comparison_basis: "paired_dsl", value_stage: "before_reconciliation", representative_webpage_count: 1,
        representative_webpages: [page.url], compared_webpage_count: 1,
        representative_url_statement_results: [{ url: page.url, status: "warning" }],
        statement_artifacts: [{ webpage_url: page.url, source_id: source.id, property_id: source.property_id,
          severity: "warning", verdict: "DIFFERENT_VALUE" }] })
    statement = Health::TransitionObservation.call(website: @site).fetch(:statement_observation)
    group = statement.fetch(:issue_groups).sole
    assert_equal 1, group[:observed_webpages]
    assert_equal 0, group[:recorded_webpage_ids_available]
    assert_empty group[:example_webpage_ids]
    assert_equal false, group[:identity_examples_truncated]
    assert_nil statement[:affected_rdf_resources]
  end

  test "inconsistent eligible population does not certify eligible tier coverage" do
    page = health_event(1)
    _run, fetch = completed_check([row(page)])
    fetch.update!(details: fetch.details.merge("candidate_webpage_count" => 4,
      "selected_candidate_tier_count" => 5, "sample_small" => false))
    lineage = Health::TransitionObservation.call(website: @site).fetch(:comparability)
    assert_equal 4, lineage[:recorded_candidate_count]
    assert_nil lineage[:recorded_eligible_candidate_count]
    assert_equal "unknown", lineage[:eligible_coverage_scope]
  end

  private

  def row(page, native: "passed", legacy: "ok")
    { url: page.url, fetch_status: native, legacy_lookup_status: legacy, attempted_condenser_fetch: true,
      compare_missing: { condenser: native != "passed", legacy: legacy != "ok" } }
  end

  def completed_check(rows, basis: "fresh_both")
    run = @site.transition_runs.create!(requested_at: 5.minutes.ago, completed_at: 1.minute.ago,
      status: "completed", configuration_digest: Distillator::TransitionFingerprint.call(@site))
    evidence = run.transition_evidences.create!(website: @site, url: rows.first.fetch(:url), check_kind: "fetch_parity",
      status: "checked", checked_at: run.completed_at, details: { fetch_basis: basis, representative_webpage_count: rows.size,
        representative_url_results: rows })
    [run, evidence]
  end
end
