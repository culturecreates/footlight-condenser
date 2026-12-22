require "test_helper"

class Health::TransitionFindingsTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  test "completed and failed observations retain distinct provenance without implying recurrence or recovery" do
    page = health_event(1).reload
    source = @sources.fetch(@title_property)
    completed = recorded_run(page, source, status: "completed", age: 5.minutes)
    failed = recorded_run(page, source, status: "failed", age: 1.minute)
    report = Health::TransitionFindings.call(website: @site)
    findings = report.fetch(:findings).select { |finding| finding[:code] == "transition_statement_value_discrepancy" }
    assert_equal [failed.id, completed.id], findings.pluck(:run_id)
    assert_equal 2, findings.pluck(:evidence_id).uniq.size
    findings.each do |finding|
      assert_equal [@site.id, "source_property", source.id, source.property_id, 1],
        finding.values_at(:website_id, :scope, :source_id, :property_id, :observed_webpages)
      assert_equal [page.id], finding[:example_webpage_ids]
      assert_equal "blocker", finding[:migration_severity]
      assert_equal "unverified", finding[:operational_corroboration]
      assert_nil finding[:priority]
      assert_nil finding[:affected_rdf_resources]
      assert_nil finding[:potential_exposure]
    end
    assert_equal "unverified", report[:current_serving_health]
    refute_includes report.to_json, "private value"
  end

  test "graph and discovery failures retain independent scope without claiming delivery" do
    page = health_event(1)
    run = @site.transition_runs.create!(requested_at: 3.minutes.ago, status: "running",
      configuration_digest: Distillator::TransitionFingerprint.call(@site))
    graph = run.transition_evidences.create!(website: @site, url: page.url, check_kind: "export_diff",
      status: "failed", checked_at: 2.minutes.ago, details: { export_compared: false, reason: "export_generation_failed" })
    run.fail!("Private workflow message", discovery_error: { webpage_id: page.id, reason: "missing_statement_extraction",
      next_action: "run_thorough" })
    findings = Health::TransitionFindings.call(website: @site).fetch(:findings).index_by { |row| row[:code] }
    discovery = findings.fetch("transition_discovery_missing_statement_extraction")
    assert_equal [run.id, "webpage", page.id, "run_thorough"], discovery.values_at(:run_id, :scope, :webpage_id, :next_action)
    assert_nil discovery[:evidence_id], "Discovery error is stored on the run itself"
    export = findings.fetch("transition_graph_export_generation_failed")
    assert_equal [run.id, graph.id, "website", "unverified"], export.values_at(:run_id, :evidence_id, :scope, :delivery_state)
    assert_nil export[:rdf_added_count]
    refute_includes findings.to_json, "Private workflow message"
  end

  test "receipt coverage uncertainty is not an affected Webpage count or publisher failure" do
    page = health_event(1)
    run = @site.transition_runs.create!(requested_at: 3.minutes.ago, completed_at: 1.minute.ago,
      status: "completed", configuration_digest: Distillator::TransitionFingerprint.call(@site))
    run.transition_evidences.create!(website: @site, url: page.url, check_kind: "fetch_parity",
      status: "failed", checked_at: run.completed_at, details: { fetch_basis: "fresh_both",
        representative_webpage_count: 2, representative_url_results: [
          { url: page.url, fetch_status: "failed", fetch_reason: "http_503", http_response_code: 503 }
        ] })
    findings = Health::TransitionFindings.call(website: @site).fetch(:findings).index_by { |row| row[:code] }
    uncertainty = findings.fetch("transition_fetch_receipt_coverage_unverified")
    assert_equal "evidence_incomplete", uncertainty[:category]
    assert_equal 2, uncertainty[:selected_webpages]
    assert_equal false, uncertainty[:receipt_coverage_complete]
    assert_nil uncertainty[:observed_webpages]
    assert_nil uncertainty[:affected_rdf_resources]
    assert_nil uncertainty[:priority]
    failure = findings.fetch("transition_fetch_http_503")
    assert_equal "Condenser", failure[:backend]
    assert_equal 1, failure[:recorded_observations]
    assert_nil failure[:observed_webpages], "Grouped occurrences are not qualified distinct identities"
  end

  test "bounded findings report exact pre-limit group count and stable order without writing" do
    page = health_event(1).reload
    source = @sources.fetch(@title_property)
    recorded_run(page, source, status: "completed", age: 5.minutes)
    recorded_run(page, source, status: "failed", age: 1.minute)
    report = nil
    assert_no_difference ["Distillator::TransitionRun.count", "Distillator::TransitionEvidence.count", "Statement.count"] do
      report = Health::TransitionFindings.call(website: @site, limit: 1)
    end
    assert_equal 2, report[:total_findings]
    assert_equal true, report[:findings_truncated]
    assert_equal 1, report.fetch(:findings).size
    assert_equal "failed", report[:findings].first[:run_status]
    assert_equal report, Health::TransitionFindings.call(website: @site, limit: 1)
  end

  test "later selected Statement failure is related evidence not proof of the same value discrepancy" do
    page = health_event(1).reload
    source = @sources.fetch(@title_property)
    run = recorded_run(page, source, status: "completed", age: 5.minutes)
    statement = page.statements.find_by!(source: source)
    record_attempt(statement, result: "failed", at: 1.minute.ago, primary: "ok")

    finding = Health::TransitionFindings.call(website: @site).fetch(:findings).sole
    overlap = finding.fetch(:operational_overlap, {})
    assert_equal "recorded_identity_examples", overlap[:basis]
    assert_equal [1, 1, 1], overlap.values_at(:example_webpages, :matched_selected_webpages, :later_failed_webpages)
    assert_equal [statement.id], overlap[:failed_statement_ids]
    assert_equal 1, overlap.dig(:later_failed_primary_results, "primary_ok")
    assert_equal run.id, finding[:run_id]
    assert_equal "unverified", finding[:operational_corroboration], "A later extraction error does not prove the same value mismatch"
    assert_nil finding[:priority]
    assert_nil finding[:affected_rdf_resources]
    assert_nil finding[:potential_exposure]
    refute_includes finding.to_json, "private attempt"
  end

  test "earlier future and unrelated attempts do not qualify as later same-identity evidence" do
    page = health_event(1).reload
    other = health_event(2).reload
    source = @sources.fetch(@title_property)
    recorded_run(page, source, status: "completed", age: 5.minutes)
    statement = page.statements.find_by!(source: source)
    record_attempt(statement, result: "failed", at: 6.minutes.ago, primary: "ok")
    record_attempt(other.statements.find_by!(source: source), result: "failed", at: 1.minute.ago, primary: "ok")
    record_attempt(page.statements.find_by!(source: @sources.fetch(@date_property)), result: "failed", at: 1.minute.ago, primary: "ok")

    finding = Health::TransitionFindings.call(website: @site).fetch(:findings).sole
    assert_equal [1, 0], finding.fetch(:operational_overlap, {}).values_at(:matched_selected_webpages, :later_failed_webpages)
    record_attempt(statement, result: "failed", at: 1.minute.from_now, primary: "ok")
    finding = Health::TransitionFindings.call(website: @site).fetch(:findings).sole
    assert_equal 0, finding.dig(:operational_overlap, :later_failed_webpages)
    assert_equal "unverified", finding[:operational_corroboration]
  end

  test "changed page URL manual values and unselected Statements cannot establish operational overlap" do
    page = health_event(1).reload
    source = @sources.fetch(@title_property)
    recorded_run(page, source, status: "completed", age: 5.minutes)
    statement = page.statements.find_by!(source: source)
    record_attempt(statement, result: "failed", at: 1.minute.ago, primary: "abort")
    statement.update_columns(selected_individual: false)
    finding = Health::TransitionFindings.call(website: @site).fetch(:findings).sole
    assert_equal 0, finding.dig(:operational_overlap, :matched_selected_webpages)

    statement.update_columns(selected_individual: true, manual: true)
    finding = Health::TransitionFindings.call(website: @site).fetch(:findings).sole
    assert_equal 0, finding.dig(:operational_overlap, :matched_selected_webpages)

    statement.update_columns(manual: false)
    page.update_column(:url, "#{page.url}-changed")
    finding = Health::TransitionFindings.call(website: @site).fetch(:findings).sole
    assert_equal 0, finding.dig(:operational_overlap, :matched_selected_webpages)
    assert_equal "unverified", finding[:operational_corroboration]
  end

  test "later saved extraction is not verified semantic recovery" do
    page = health_event(1).reload
    source = @sources.fetch(@title_property)
    recorded_run(page, source, status: "completed", age: 5.minutes)
    statement = page.statements.find_by!(source: source)
    record_attempt(statement, result: "saved", at: 1.minute.ago, primary: "ok")

    finding = Health::TransitionFindings.call(website: @site).fetch(:findings).sole
    overlap = finding.fetch(:operational_overlap, {})
    assert_equal 1, overlap[:later_saved_webpages]
    assert_equal 0, overlap[:later_failed_webpages]
    assert_equal "unverified", finding[:operational_corroboration]
    assert_nil finding[:priority]
    assert_nil finding[:affected_rdf_resources]
  end

  test "potential exposure counts current Event identities using effective selected nonmanual membership" do
    first = health_event(1).reload
    health_event(2, rdf_uri: first.rdf_uri, language: "en")
    health_event(3)
    unselected = health_event(4)
    manual = health_event(5)
    health_event(6, pending: true)
    health_event(7, dates: false)
    source = @sources.fetch(@title_property)
    source.update!(selected: false)
    unselected.statements.find_by!(source: source).update_columns(selected_individual: false)
    manual.statements.find_by!(source: source).update_columns(manual: true)
    recorded_run(first.reload, source, status: "completed", age: 5.minutes)
    evidence = Health::Evidence.new(website: @site)

    finding = Health::TransitionFindings.call(website: @site, evidence: evidence).fetch(:findings).sole
    exposure = finding.fetch(:potential_exposure)
    assert_equal "current_stored_selected_nonmanual_membership", exposure[:basis]
    assert_equal true, exposure[:complete_scope]
    assert_equal 7, exposure[:assessed_webpages]
    assert_equal 2, exposure[:current_event_identities]
    assert_equal 3, exposure[:current_webpages]
    assert_equal 1, exposure[:unresolved_only_event_identities]
    assert_equal 1, finding[:observed_webpages]
    assert_nil finding[:affected_rdf_resources]
    assert_nil finding[:priority]
    assert_equal "unverified", finding[:operational_corroboration]
  end

  test "sampled Health scope reports only observed source membership and never extrapolates" do
    first = health_event(1).reload
    health_event(2)
    source = @sources.fetch(@title_property)
    recorded_run(first, source, status: "completed", age: 5.minutes)
    evidence = Health::Evidence.new(website: @site, limit: 1)
    finding = Health::TransitionFindings.call(website: @site, evidence: evidence).fetch(:findings).sole
    exposure = finding.fetch(:potential_exposure)
    assert_equal [1, 2, false], exposure.values_at(:assessed_webpages, :scope_webpages, :complete_scope)
    assert_equal 1, exposure[:current_event_identities]
    assert_nil exposure[:website_current_event_identities]
    assert_nil finding[:affected_rdf_resources]
  end

  test "changed Source Property does not establish exposure to the recorded Source Property finding" do
    page = health_event(1).reload
    source = @sources.fetch(@title_property)
    recorded_run(page, source, status: "completed", age: 5.minutes)
    replacement = Property.create!(rdfs_class: @event_class, label: "Other title", uri: "urn:other-title")
    source.update_column(:property_id, replacement.id)
    evidence = Health::Evidence.new(website: @site)
    finding = Health::TransitionFindings.call(website: @site, evidence: evidence).fetch(:findings).sole
    assert_nil finding[:potential_exposure]
    assert_nil finding[:priority]
    assert_nil finding[:affected_rdf_resources]
  end

  private

  def record_attempt(statement, result:, at:, primary:)
    statement.update_columns(fetch_provenance: { "attempt" => { "result" => result, "recorded_at" => at.iso8601(6),
      "primary" => { "result" => primary }, "private" => "private attempt" } })
  end

  def recorded_run(page, source, status:, age:)
    run = @site.transition_runs.create!(requested_at: age.ago - 1.minute, completed_at: age.ago,
      status: status, configuration_digest: Distillator::TransitionFingerprint.call(@site))
    run.transition_evidences.create!(website: @site, url: page.url, check_kind: "statement_delta", status: "failed",
      checked_at: run.completed_at, details: { comparison_basis: "paired_dsl", value_stage: "before_reconciliation",
        representative_webpage_count: 1, representative_webpage_ids: [page.id], representative_webpages: [page.url],
        receipt_identity_basis: "webpage_id_and_url_v1", compared_webpage_count: 1,
        representative_url_statement_results: [{ webpage_id: page.id, url: page.url, status: "failed" }],
        statement_artifacts: [{ webpage_id: page.id, webpage_url: page.url, source_id: source.id,
          property_id: source.property_id, severity: "blocker", verdict: "DIFFERENT_VALUE", legacy: "private value" }] })
    run
  end
end
