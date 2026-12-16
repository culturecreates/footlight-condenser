module Health
  # Historical diagnostic evidence, not ordinary serving-backend telemetry.
  # Bind all counts to one completed run. Do not reclassify retrievals or use
  # diagnostic observations to qualify activation, close incidents or fetch.
  class TransitionObservation
    def self.call(website:, as_of: Time.current)
      scope = website.transition_runs.current_checks.where("requested_at <= ?", as_of)
      latest = scope.order(id: :desc).first
      completed = scope.completed.where("completed_at <= ?", as_of).order(completed_at: :desc, id: :desc).first
      result = { basis: "transition_diagnostic", latest_run_id: latest&.id, latest_run_status: latest&.status,
        completed_run_id: completed&.id, completed_at: completed&.completed_at&.iso8601(6),
        current_serving_health: "unverified", state: "unverified" }
      return result unless completed

      phases = completed.transition_evidences.where(website_id: website.id).where("checked_at <= ?", as_of)
        .order(:id).group_by(&:check_kind)
      duplicates = phases.select { |_, records| records.length > 1 }
      result[:ambiguous_phase_evidence_ids] = duplicates.transform_values { |records| records.map(&:id) } if duplicates.any?
      records = phases.select { |_, entries| entries.one? }.transform_values(&:first)
      fetch = records["fetch_parity"]
      return result unless fetch

      details = fetch.details.to_h
      summary = Distillator::TransitionFetchSummary.call(fetch_details: details,
        statement_details: records["statement_delta"]&.details)
      complete_rows = summary.coverage_complete
      # A failed diagnostic may have skipped requests. Counts below are
      # available results out of selected webpages, not HTTP success rates.
      result.merge(state: complete_rows && summary.fresh && !summary.condenser_succeeded.nil? &&
          !summary.wringer_available.nil? ? "observed" : "unverified",
        observed_at: fetch.checked_at.iso8601(6), evidence_ref: { kind: fetch.class.name, id: fetch.id },
        run_scope_comparable: completed.configuration_digest == Distillator::TransitionFingerprint.call(website),
        fresh_both: summary.fresh, selected_webpages: summary.selected,
        receipt_coverage_complete: complete_rows, receipt_coverage_basis: summary.coverage_basis,
        condenser_attempted: summary.attempted,
        condenser_results_available: complete_rows ? summary.condenser_succeeded : nil,
        wringer_results_available: complete_rows ? summary.wringer_available : nil,
        paired_results_available: complete_rows ? summary.paired : nil,
        issue_groups: summary.issues.group_by { |issue| [issue[:backend], issue[:code]] }.map do |(backend, code), issues|
          { backend: backend, code: code, observations: issues.size }
        end)
    end
  end
end
