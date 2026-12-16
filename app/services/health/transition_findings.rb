# frozen_string_literal: true

module Health
  # Diagnostic findings over qualified retained observations. This layer does
  # not establish current serving health, operational exposure or priority.
  class TransitionFindings
    VERSION = 1
    MAX_FINDINGS = 50
    BACKENDS = ["Condenser", "Wringer", "Both backends", "Transition check"].freeze
    INCOMPLETE_FETCH_CODES = %w[receipt_coverage_unverified missing_fetch_evidence duplicate_fetch_evidence
      fetch_evidence_identity_mismatch invalid_fetch_evidence contradictory_fetch_attempt
      fetch_profile_identity_unverified transition_check_timeout_budget_exceeded].freeze

    def self.call(website:, as_of: nil, limit: MAX_FINDINGS, observation: nil, evidence: nil)
      raise ArgumentError, "Invalid findings limit" unless limit.is_a?(Integer) && limit.between?(1, MAX_FINDINGS)

      as_of ||= evidence&.as_of || Time.current
      if evidence && (evidence.website.id != website.id || evidence.as_of != as_of)
        raise ArgumentError, "Exposure evidence must belong to the same Website and observation cutoff"
      end
      observation ||= TransitionObservation.call(website: website, as_of: as_of)
      new(website.id, observation, limit, as_of, evidence).call
    end

    def initialize(website_id, observation, limit, as_of, evidence)
      @website_id, @observation, @limit, @as_of, @evidence = website_id, observation, limit, as_of, evidence
    end

    def call
      findings = []
      if (id = @observation[:completed_run_id])
        findings.concat(phase_findings(@observation, @observation, id, "completed"))
      end
      if (attempt = @observation[:latest_failed_attempt])
        id = attempt.fetch(:run_id)
        findings.concat(phase_findings(attempt, attempt[:fetch_observation], id, "failed"))
        findings.concat(discovery_findings(attempt))
      end
      # Recency and stable identifiers determine presentation order, not urgency.
      findings.sort_by! do |finding|
        [-Time.iso8601(finding.fetch(:observed_at)).to_f, -finding[:run_id], finding[:code],
          finding[:source_id].to_i, finding[:property_id].to_i, finding[:backend].to_s,
          finding[:verdict].to_s, finding[:acquisition_profile].to_s, finding[:migration_severity].to_s, finding[:field].to_s]
      end
      displayed = TransitionOperationalOverlap.call(website_id: @website_id, findings: findings.first(@limit), as_of: @as_of)
      TransitionExposure.call(findings: displayed, evidence: @evidence) if @evidence
      { schema_version: VERSION, website_id: @website_id, basis: "qualified_transition_diagnostics",
        current_serving_health: "unverified", total_findings: findings.size, findings_truncated: findings.size > @limit,
        findings: displayed }
    end

    private

    def base(run_id, run_status, observed_at, code, scope, evidence_id: nil)
      { website_id: @website_id, run_id: run_id, run_status: run_status, evidence_id: evidence_id,
        observed_at: observed_at, code: code, scope: scope, operational_corroboration: "unverified",
        priority: nil, affected_rdf_resources: nil, potential_exposure: nil, observed_webpages: nil }
    end

    def phase_base(phase, run_id, run_status, code, scope)
      base(run_id, run_status, phase.fetch(:observed_at), code, scope, evidence_id: phase.dig(:evidence_ref, :id))
    end

    def phase_findings(run, fetch, id, status)
      fetch_findings(fetch, id, status) + statement_findings(run[:statement_observation], id, status) +
        graph_findings(run[:graph_observation], id, status)
    end

    def fetch_findings(phase, id, status)
      return [] unless phase && phase[:evidence_ref]

      Array(phase[:issue_groups]).filter_map do |group|
        code = diagnostic_code(group[:code])
        next unless code && BACKENDS.include?(group[:backend])

        incomplete = INCOMPLETE_FETCH_CODES.include?(code)
        phase_base(phase, id, status, "transition_fetch_#{code}", incomplete ? "diagnostic_scope" : "website")
          .merge(phase: "fetch", category: incomplete ? "evidence_incomplete" : "fetch_issue",
            backend: group[:backend], recorded_observations: group[:observations],
            **phase.slice(:selected_webpages, :receipt_coverage_complete, :receipt_coverage_basis,
              :condenser_attempted, :paired_results_available, :fresh_both, :comparability))
      end
    end

    def statement_findings(phase, id, status)
      return [] unless phase && phase[:evidence_ref]

      Array(phase[:issue_groups]).map do |group|
        phase_base(phase, id, status, "transition_statement_#{group.fetch(:category)}", "source_property")
          .merge(phase: "statements", **group.slice(:category, :source_id, :property_id, :verdict, :migration_severity,
            :acquisition_profile, :observed_webpages, :example_webpage_ids, :identity_examples_truncated,
            :recorded_webpage_ids_available, :value_discrepancy_observed, :example_webpage_identity_digests),
            **phase.slice(:selected_webpages, :compared_webpages, :receipt_coverage_complete,
              :receipt_coverage_basis, :comparison_basis, :value_stage))
      end
    end

    def graph_findings(phase, id, status)
      return [] unless phase && phase[:evidence_ref]

      reason = if phase[:reason] == "export_generation_failed"
        "export_generation_failed"
      elsif phase[:graph_diff_performed] == true &&
          [phase[:rdf_added_count], phase[:rdf_removed_count]].any? { |count| count.is_a?(Integer) && count.positive? }
        "rdf_difference"
      end
      return [] unless reason

      [phase_base(phase, id, status, "transition_graph_#{reason}", "website")
        .merge(phase: "export", category: reason, **phase.slice(:graph_diff_performed, :comparison_complete,
          :rdf_added_count, :rdf_removed_count, :webpage_export_verification, :delivery_state))]
    end

    def discovery_findings(attempt)
      id = attempt.fetch(:run_id)
      at = attempt.fetch(:failed_at)
      findings = []
      if (error = attempt[:discovery_error]) && (reason = diagnostic_code(error[:reason]))
        findings << base(id, "failed", at, "transition_discovery_#{reason}", error[:webpage_id] ? "webpage" : "website")
          .merge(phase: "discovery", category: "discovery_error", **error.slice(:webpage_id, :next_action))
      end
      attempt.fetch(:discovery_blocked_field_counts, {}).each do |field, count|
        findings << base(id, "failed", at, "transition_discovery_required_field_unavailable", "rdf_resource")
          .merge(phase: "discovery", category: "required_field_unavailable", field: field, affected_rdf_resources: count)
      end
      findings
    end

    def diagnostic_code(value)
      value if value.is_a?(String) && value.match?(/\A[a-z0-9_]{1,80}\z/)
    end
  end
end
