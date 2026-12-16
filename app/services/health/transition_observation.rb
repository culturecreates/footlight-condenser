module Health
  # Retained diagnostics, not ordinary serving-backend telemetry. Bind each
  # observation to its own run. Never authorize activation or close incidents.
  class TransitionObservation
    def self.call(website:, as_of: Time.current)
      scope = website.transition_runs.current_checks.where("requested_at <= ?", as_of)
      latest = scope.order(id: :desc).first
      completed = scope.completed.where("completed_at <= ?", as_of).order(completed_at: :desc, id: :desc).first
      failed = scope.where(status: "failed").where("completed_at <= ?", as_of).order(id: :desc).first
      latest_status = latest&.status
      if latest_status.in?(%w[completed failed]) && (!latest.completed_at || latest.completed_at > as_of)
        latest_status = "unverified"
      end
      result = { basis: "transition_diagnostic", latest_run_id: latest&.id, latest_run_status: latest_status,
        completed_run_id: completed&.id, completed_at: completed&.completed_at&.iso8601(6),
        current_serving_health: "unverified", state: "unverified" }
      return result unless completed || failed

      fingerprint = Distillator::TransitionFingerprint.call(website)
      if failed
        result[:latest_failed_attempt] = failed_attempt(failed, website.id, fingerprint, completed, latest, as_of)
      end
      return result unless completed

      records, ambiguous = phase_receipts(completed, website.id, as_of)
      result[:ambiguous_phase_evidence_ids] = ambiguous if ambiguous.any?
      result.merge(fetch_observation(records, completed, fingerprint) || {})
    end

    def self.phase_receipts(run, website_id, as_of)
      phases = run.transition_evidences.where(website_id: website_id, check_kind: Distillator::TransitionEvidence::REPORT_CHECK_KINDS)
        .where("checked_at <= ?", as_of).order(:id).group_by(&:check_kind)
      ambiguous = phases.select { |_, records| records.length > 1 }.transform_values { |records| records.map(&:id) }
      [phases.select { |_, entries| entries.one? }.transform_values(&:first), ambiguous]
    end

    def self.failed_attempt(run, website_id, fingerprint, completed, latest, as_of)
      records, ambiguous = phase_receipts(run, website_id, [as_of, run.completed_at].min)
      progress = run.progress.to_h
      attempt = { run_id: run.id, status: "failed", phase: diagnostic_code(progress["phase"]),
        requested_at: run.requested_at.iso8601(6), failed_at: run.completed_at.iso8601(6),
        comparison_complete: false, run_scope_comparable: run.configuration_digest == fingerprint,
        newer_than_completed: completed.nil? || run.id > completed.id, latest_requested_run: run.id == latest&.id,
        phase_evidence: records.transform_values { |record| { evidence_id: record.id, status: record.status, checked_at: record.checked_at.iso8601(6) } } }
      attempt[:ambiguous_phase_evidence_ids] = ambiguous if ambiguous.any?
      if (error = progress["discovery_error"]).is_a?(Hash)
        diagnostic = { reason: diagnostic_code(error["reason"]), next_action: diagnostic_code(error["next_action"]) }.compact
        id = error["webpage_id"]
        diagnostic[:webpage_id] = id if id.is_a?(Integer) && id.positive?
        attempt[:discovery_error] = diagnostic if diagnostic.any?
      end
      if progress["discovery_blockers"].is_a?(Array)
        resources = {}
        progress["discovery_blockers"].each do |blocker|
          next unless blocker.is_a?(Hash) && blocker["rdf_uri"].is_a?(String) && blocker["rdf_uri"].present?

          fields = resources[blocker["rdf_uri"]] ||= Set.new
          Array(blocker["fields"]).each do |entry|
            field = entry["field"] if entry.is_a?(Hash)
            fields << field if field.is_a?(String) && field.present? && field.length <= 80
          end
        end
        attempt[:discovery_blocked_resource_count] = resources.size if resources.any?
        attempt[:discovery_blocked_field_counts] = resources.values.flat_map(&:to_a).tally if resources.any?
      end
      fetch = fetch_observation(records, run, fingerprint)
      attempt[:fetch_observation] = fetch if fetch
      attempt
    end

    def self.diagnostic_code(value)
      value if value.is_a?(String) && value.match?(/\A[a-z0-9_]{1,80}\z/)
    end

    def self.fetch_observation(records, run, fingerprint)
      fetch = records["fetch_parity"]
      return unless fetch

      summary = Distillator::TransitionFetchSummary.call(fetch_details: fetch.details,
        statement_details: records["statement_delta"]&.details)
      complete_rows = summary.coverage_complete
      # Counts describe availability out of selected pages, not success rates.
      { state: complete_rows && summary.fresh && !summary.condenser_succeeded.nil? &&
          !summary.wringer_available.nil? ? "observed" : "unverified",
        observed_at: fetch.checked_at.iso8601(6), evidence_ref: { kind: fetch.class.name, id: fetch.id },
        run_scope_comparable: run.configuration_digest == fingerprint,
        fresh_both: summary.fresh, selected_webpages: summary.selected,
        receipt_coverage_complete: complete_rows, receipt_coverage_basis: summary.coverage_basis,
        condenser_attempted: summary.attempted,
        condenser_results_available: complete_rows ? summary.condenser_succeeded : nil,
        wringer_results_available: complete_rows ? summary.wringer_available : nil,
        paired_results_available: complete_rows ? summary.paired : nil,
        issue_groups: summary.issues.group_by { |issue| [issue[:backend], issue[:code]] }.map do |(backend, code), issues|
          { backend: backend, code: code, observations: issues.size }
        end }
    end

    private_class_method :phase_receipts, :failed_attempt, :diagnostic_code, :fetch_observation
  end
end
