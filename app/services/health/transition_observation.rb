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
        result[:latest_failed_attempt] = failed_attempt(failed, website, fingerprint, completed, latest, as_of)
      end
      return result unless completed

      records, ambiguous = phase_receipts(completed, website.id, [as_of, completed.completed_at].min)
      result[:ambiguous_phase_evidence_ids] = ambiguous if ambiguous.any?
      result.merge!(fetch_observation(records, completed, fingerprint, website, as_of) || {})
      result.merge!(extraction_observations(records))
    end

    def self.phase_receipts(run, website_id, as_of)
      phases = run.transition_evidences.where(website_id: website_id, check_kind: Distillator::TransitionEvidence::REPORT_CHECK_KINDS)
        .where("checked_at <= ?", as_of).order(:id).group_by(&:check_kind)
      ambiguous = phases.select { |_, records| records.length > 1 }.transform_values { |records| records.map(&:id) }
      [phases.select { |_, entries| entries.one? }.transform_values(&:first), ambiguous]
    end

    def self.failed_attempt(run, website, fingerprint, completed, latest, as_of)
      records, ambiguous = phase_receipts(run, website.id, [as_of, run.completed_at].min)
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
      fetch = fetch_observation(records, run, fingerprint, website, as_of)
      attempt[:fetch_observation] = fetch if fetch
      attempt.merge!(extraction_observations(records))
    end

    # Use identical phase qualification regardless of terminal run status.
    def self.extraction_observations(records)
      { statement_observation: statement_observation(records), graph_observation: graph_observation(records["export_diff"]) }.compact
    end

    # Only mine artifacts whose page identity is independently established by
    # the Statement phase. Inconclusive rows may retain actual comparisons.
    # Never infer current RDF identities or Source membership from today's DB.
    IDENTITY_EXAMPLE_LIMIT = 10

    def self.statement_observation(records)
      evidence = records["statement_delta"]
      return unless evidence

      details = evidence.details.to_h.with_indifferent_access
      fetch = records["fetch_parity"]&.details.to_h.with_indifferent_access
      selected = details[:representative_webpage_count] || fetch[:representative_webpage_count]
      rows, complete, basis = Distillator::TransitionFetchSummary.statement_receipt_coverage(
        fetch_details: fetch, statement_details: details, selected: selected)
      page_rows = rows.select { |row| %w[passed warning failed unverified inconclusive].include?(row[:status]) }
        .index_by { |row| row[:url] }
      groups = {}
      comparator = Distillator::MigrationComparator
      verdicts = comparator::STATEMENT_VERDICT_PRECEDENCE + [Distillator::StatementParityCheck::ACQUISITION_UNVERIFIED]
      Array(details[:statement_artifacts]).each do |raw|
        next unless raw.is_a?(Hash)

        artifact = raw.with_indifferent_access
        page = page_rows[artifact[:webpage_url]]
        next unless page && page[:webpage_id] == artifact[:webpage_id]
        next unless artifact[:source_id].is_a?(Integer) && artifact[:source_id].positive?
        next unless verdicts.include?(artifact[:verdict])
        next unless %w[blocker warning unverified].include?(artifact[:severity])

        property_id = artifact[:property_id]
        property_id = nil unless property_id.is_a?(Integer) && property_id.positive?
        profile = %w[primary optional_rendered].include?(artifact[:acquisition_profile]) ? artifact[:acquisition_profile] : nil
        verdict = artifact[:verdict]
        error_types = artifact.values_at(:legacy_error, :condenser_error).filter_map do |error|
          error.with_indifferent_access[:error_type] if error.is_a?(Hash)
        end
        # Reuse the comparator's shared-error and reconciliation classifiers;
        # unsupported acquisition and lookup errors are not value differences.
        category = if verdict == Distillator::StatementParityCheck::ACQUISITION_UNVERIFIED
          "acquisition_unverified"
        elsif error_types.any? { |type| type.to_s.match?(/FetchUnsupported|MissingComparisonHtml/) }
          "acquisition_unverified"
        elsif comparator.reconciliation_failure?(artifact)
          "reconciliation_unverified"
        elsif verdict == comparator::SHARED_EXTRACTION_ERROR || comparator.shared_extraction_failure?(artifact)
          "shared_extraction_failure"
        elsif verdict == comparator::PARSE_ERROR
          "extraction_failure"
        else
          "value_discrepancy"
        end
        key = [artifact[:source_id], property_id, verdict, artifact[:severity], profile, category]
        (groups[key] ||= Set.new) << (page[:webpage_id] || page[:url])
      end
      recorded_urls = page_rows.values.select { |page| page[:webpage_id].is_a?(Integer) && page[:webpage_id].positive? }
        .to_h { |page| [page[:webpage_id], page[:url]] }
      issue_groups = groups.map do |(source_id, property_id, verdict, severity, profile, category), pages|
        ids = pages.select { |id| id.is_a?(Integer) && id.positive? }.sort
        { source_id: source_id, property_id: property_id, verdict: verdict, migration_severity: severity,
          acquisition_profile: profile, category: category, value_discrepancy_observed: category == "value_discrepancy",
          observed_webpages: pages.size, example_webpage_ids: ids.first(IDENTITY_EXAMPLE_LIMIT),
          identity_examples_truncated: ids.size > IDENTITY_EXAMPLE_LIMIT, recorded_webpage_ids_available: ids.size,
          example_webpage_identity_digests: ids.first(IDENTITY_EXAMPLE_LIMIT).to_h { |id| [id.to_s, Digest::SHA256.hexdigest(recorded_urls.fetch(id))] } }
      end
      # Reuse the count contract, including rejection of duplicate rows and
      # inconsistent aggregate counts. No valid count implies semantic parity.
      summary = Distillator::TransitionFetchSummary.call(fetch_details: fetch, statement_details: details)
      { evidence_ref: { kind: evidence.class.name, id: evidence.id }, observed_at: evidence.checked_at.iso8601(6),
        status: evidence.status, comparison_basis: diagnostic_code(details[:comparison_basis]),
        value_stage: diagnostic_code(details[:value_stage]), selected_webpages: selected,
        receipt_coverage_complete: complete, receipt_coverage_basis: basis,
        compared_webpages: complete ? summary.compared : nil, issue_groups: issue_groups,
        affected_rdf_resources: nil }
    end

    # Graph comparison receipts refer to a Website graph, never delivery.
    # Absence of a performed diff cannot establish zero graph differences.
    def self.graph_observation(evidence)
      return unless evidence

      details = evidence.details.to_h.with_indifferent_access
      performed = details[:graph_diff_performed]
      performed = false if performed.nil? && details[:reason] == "export_generation_failed"
      performed = true if performed.nil? && details[:export_compared] == true
      performed = nil unless [true, false].include?(performed)
      scope = details[:graph_diff_scope] == "website" || performed == true ? "website" : nil
      { evidence_ref: { kind: evidence.class.name, id: evidence.id }, observed_at: evidence.checked_at.iso8601(6),
        status: evidence.status, reason: diagnostic_code(details[:reason]), scope: scope,
        graph_diff_performed: performed, comparison_complete: performed == true && details[:export_compared] == true,
        rdf_added_count: performed == true ? evidence.rdf_added_count : nil,
        rdf_removed_count: performed == true ? evidence.rdf_removed_count : nil,
        webpage_export_verification: false, delivery_state: "unverified" }
    end

    # Compare retained lineage to currently stored configuration, not a
    # reconstructed historical database. Age is independent of compatibility.
    # A matching sampled scope never establishes current serving health.
    def self.comparability(evidence, website, as_of)
      details = evidence.details.to_h.with_indifferent_access
      coverage = details[:validation_coverage]
      coverage = {} unless coverage.is_a?(Hash)
      recorded_configuration = coverage[:configuration]
      configuration = digest_present?(recorded_configuration) ?
        (recorded_configuration == Distillator::TransitionFingerprint.configuration(website) ? "matching" : "changed") : "unknown"
      selected = details[:representative_webpage_count]
      selected = nil unless selected.is_a?(Integer) && selected >= 0
      candidate = details[:candidate_webpage_count]
      candidate = nil unless candidate.is_a?(Integer) && candidate >= 0
      scope = if selected && candidate && selected <= candidate
        if selected < candidate
          "sample"
        elsif details[:sample_small] != true
          "recorded_candidate_scope"
        else
          "unknown"
        end
      else
        "unknown"
      end
      eligible = details[:selected_candidate_tier_count]
      eligible = nil unless eligible.is_a?(Integer) && eligible >= 0 && (!candidate || eligible <= candidate)
      eligible_scope = if selected && eligible && selected <= eligible
        if selected < eligible
          "sample"
        elsif details[:sample_small] != true
          "recorded_eligible_tier"
        else
          "unknown"
        end
      else
        "unknown"
      end
      contract = details[:dsl_contract_version]
      { recorded_configuration: configuration,
        sampled_page_lineage: sampled_page_lineage(coverage, details, website, selected),
        dsl_contract: contract.present? ? (contract == Dsl::Core::AlgorithmRunner::CONTRACT_VERSION ? "matching" : "changed") : "unknown",
        recorded_sample_size: selected, recorded_candidate_count: candidate, coverage_scope: scope,
        recorded_eligible_candidate_count: eligible, eligible_coverage_scope: eligible_scope,
        evidence_age_seconds: (as_of - evidence.checked_at).round,
        comparison_target: "current_stored_configuration" }
    end

    def self.sampled_page_lineage(coverage, details, website, selected)
      recorded = coverage[:pages]
      ids = details[:representative_webpage_ids]
      urls = details[:representative_webpages]
      return "unknown" unless selected&.positive? && recorded.is_a?(Hash) &&
        ids.is_a?(Array) && urls.is_a?(Array) && ids.size == selected && urls.size == selected &&
        ids.all? { |id| id.is_a?(Integer) && id.positive? } && ids.uniq.size == selected &&
        urls.all? { |url| url.is_a?(String) && url.present? } && urls.uniq.size == selected &&
        recorded.keys.sort == ids.map(&:to_s).sort && recorded.values.all? { |digest| digest_present?(digest) }

      pages = website.webpages.where(id: ids).to_a
      return "changed" unless pages.size == selected && pages.to_h { |page| [page.id, page.url] } == ids.zip(urls).to_h

      Distillator::TransitionFingerprint.event_pages(pages) == recorded ? "matching" : "changed"
    end

    def self.digest_present?(value)
      value.is_a?(String) && value.match?(/\A[0-9a-f]{64}\z/)
    end

    def self.diagnostic_code(value)
      value if value.is_a?(String) && value.match?(/\A[a-z0-9_]{1,80}\z/)
    end

    def self.fetch_observation(records, run, fingerprint, website, as_of)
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
        comparability: comparability(fetch, website, as_of),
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

    private_class_method :phase_receipts, :failed_attempt, :diagnostic_code, :fetch_observation, :statement_observation, :graph_observation,
      :comparability, :sampled_page_lineage, :digest_present?, :extraction_observations
  end
end
