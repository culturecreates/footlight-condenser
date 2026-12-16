# frozen_string_literal: true

# Run with bin/rails runner in local development. No jobs, exports, fresh
# Transition checks, repairs or baseline captures. Output is a bounded,
# current stored-evidence comparison, not a historical reconstruction.
require "json"

abort "Local development only" unless Rails.env.development?
connection = ActiveRecord::Base.connection
abort "Existing transaction" if connection.transaction_open?
expected = ENV.fetch("EXPECTED_DB") { abort "Set EXPECTED_DB to the intended local database name" }
abort "Unexpected database" unless connection.select_value("SELECT current_database()") == expected

patterns = {
  "Place des Arts" => /placedesarts/,
  "Amphitheatre Cogeco" => /amphitheatrecogeco|cogeco/,
  "Danse Danse" => /dansedanse/,
  "Co-motion" => /comotion/,
  "Burlington" => /burlington/
}
normalize = ->(value) { I18n.transliterate(value.to_s).downcase.gsub(/[^a-z0-9]/, "") }
issue_fields = %i[code priority effective_priority priority_adjustment state observed_at affected_count affected_unit affected_webpages attention_rank]
observation_fields = %i[basis latest_run_id latest_run_status completed_run_id completed_at state observed_at evidence_ref
  run_scope_comparable comparability fresh_both selected_webpages receipt_coverage_complete receipt_coverage_basis
  condenser_attempted condenser_results_available wringer_results_available paired_results_available ambiguous_phase_evidence_ids]
phase_fields = %i[evidence_ref observed_at status reason selected_webpages compared_webpages receipt_coverage_complete
  receipt_coverage_basis comparison_basis value_stage graph_diff_performed comparison_complete rdf_added_count
  rdf_removed_count webpage_export_verification delivery_state]

snapshot = ActiveRecord::Base.transaction(isolation: :repeatable_read) do
  connection.execute("SET TRANSACTION READ ONLY")
  connection.execute("SET LOCAL statement_timeout = '30s'")
  abort "Read-only guard failed" unless connection.select_value("SHOW transaction_read_only") == "on"
  now = Time.current
  websites = Website.order(:id).to_a
  eligible = Health::PortfolioScope.select(websites)
  matches = patterns.transform_values do |pattern|
    websites.select { |site| [site.name, site.seedurl].any? { |value| normalize.call(value).match?(pattern) } }
  end
  candidates = matches.transform_values do |sites|
    sites.map { |site| { id: site.id, name: site.name, seedurl: site.seedurl, operational: eligible.include?(site) } }
  end
  if ENV["SAMPLE_WEBSITE_IDS"].present?
    ids = ENV.fetch("SAMPLE_WEBSITE_IDS").split(",").map { |value| Integer(value, 10) }.uniq
    abort "Choose one to five explicit Website IDs" unless ids.size.between?(1, 5)
    selected = ids.map { |id| websites.find { |site| site.id == id } || abort("Unknown Website ID #{id}") }
    selection_basis = "operator_explicit_ids"
  else
    selected = matches.values.filter_map do |sites|
      operational = sites.select { |site| eligible.include?(site) }
      operational.sole if operational.one?
    end.uniq(&:id)
    selection_basis = "unique_operational_name_or_seed_matches"
  end
  ranked_sites = selected.select { |site| eligible.include?(site) }
  portfolio = Health::PortfolioOperations.call(websites: ranked_sites, as_of: now)
  central = Health::CentralActionRanks.capture(ranked_sites, as_of: now)
  rows = selected.map do |site|
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    report = Health::Assessment.call(website: site, as_of: now)
    transition = report.fetch(:transition_observation)
    findings = report.fetch(:transition_findings)
    phase_summary = ->(run) { run.slice(*observation_fields).merge(
      statements: run[:statement_observation]&.slice(*phase_fields),
      graph: run[:graph_observation]&.slice(*phase_fields)) }
    failed = transition[:latest_failed_attempt]
    primary = central[:primary][site.id]
    cycle = report.fetch(:refresh_observation)
    acquisition = report.fetch(:acquisition_observation)
    cycles = Distillator::RefreshCycle.where(website_id: site.id).order(id: :desc).limit(3)
      .pluck(:id, :operation_kind, :status, :refresh_stage, :created_at, :completed_at)
      .map { |id, kind, status, stage, created_at, completed_at| { id: id, kind: kind, status: status,
        stage: stage, created_at: created_at, completed_at: completed_at } }
    {
      website_id: site.id, name: site.name, operational_status: site.operational_status,
      mode: site.distillator_mode, business_importance: site.business_importance, client: site.business_client?,
      health: { dimensions: report[:dimensions].transform_values { |dimension| dimension[:state] },
        confidence: report[:confidence].slice(:inspected_webpages, :scope_webpages, :complete_sample, :semantic_accuracy),
        cohorts: report[:cohorts], operational_issues: report[:operational_issues].map { |issue| issue.slice(*issue_fields) } },
      transition: phase_summary.call(transition).merge(latest_failed_attempt: failed && failed.slice(
        :run_id, :status, :phase, :requested_at, :failed_at, :newer_than_completed, :latest_requested_run,
        :discovery_error, :discovery_blocked_resource_count, :discovery_blocked_field_counts, :ambiguous_phase_evidence_ids)
        .merge(fetch: failed[:fetch_observation]&.slice(*observation_fields), phases: phase_summary.call(failed))),
      transition_findings: findings.except(:findings).merge(findings: findings.fetch(:findings).map { |finding| finding.except(:example_webpage_identity_digests) }),
      refresh: cycle.except(:issue).merge(issue: cycle[:issue]&.slice(*issue_fields)), recent_cycles: cycles,
      acquisition: acquisition.slice(:basis, :current_origin_health, :events, :resource_lists, :blocked_fetches)
        .transform_values { |value| value.is_a?(Hash) ? value.except(:failed_attempt_breakdown) : value },
      delivery: report[:delivery_expectation]&.slice(:state, :scheduled_at, :deadline, :last_successful_import_at),
      portfolio_findings: portfolio[:findings].select { |issue| issue[:website_id] == site.id }.map { |issue| issue.slice(*issue_fields) },
      central_primary: primary && { code: primary.code, priority: primary.priority, category: primary.category,
        effective_priority: primary.evidence&.dig(:effective_priority) },
      central_actions: central[:actions].fetch(site.id, []).map { |action| { code: action.code, priority: action.priority,
        category: action.category, effective_priority: action.evidence&.dig(:effective_priority) } },
      assessment_elapsed_ms: ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
    }
  end
  { captured_at: now.iso8601(6), environment: Rails.env.to_s, database: expected, selection_basis: selection_basis,
    candidates: candidates, selected_count: selected.size, ranked_subset_count: ranked_sites.size,
    basis: "local_current_stored_evidence_only", limitations: [
      "Local data may not contain the staging refresh campaign or current staging receipts.",
      "Only latest completed and failed Transition runs and bounded finding groups/examples; no complete history.",
      "Central and portfolio actions are scoped to the selected eligible Websites, not global positions.",
      "Potential exposure and related later receipts do not establish same cause, confirmed affected Events or recovery."
    ], sites: rows }
end
puts JSON.pretty_generate(snapshot.as_json)
