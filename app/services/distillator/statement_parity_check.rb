require "digest"

module Distillator
  class StatementParityCheck
    DIAGNOSTIC_BYTES = 1024
    VALUE_STAGE = "before_reconciliation".freeze
    ACQUISITION_UNVERIFIED = "ACQUISITION_UNVERIFIED".freeze
    Result = Struct.new(:status, :reason, :artifacts, :url_results, :critical_failures, :optional_failures,
      :comparison_count, :slowest_sources, :timings, keyword_init: true)

    def self.call(website:, webpages:, url_results:, refresh_helper:, comparator: Distillator::MigrationComparator,
      strict: false, stop_requested: nil, progress: nil, compact_evidence: false, snapshot_reader: nil, source_lookup: nil, required_event_fields: nil)
      source_lookup ||= ->(page) do
        Statements::RefreshWebpageStatementsService.sources_for_webpage(page, default_language: website.default_language)
      end
      artifacts = []
      timings = {}
      comparison_count = 0
      inputs = url_results.group_by { |row| row[:webpage_id] || row[:url] }
      rows = webpages.each_with_index.map do |page, index|
        progress&.call(index, webpages.length, timings)
        if stop_requested&.call
          next { webpage_id: page.id, url: page.url, status: "inconclusive", reason: "transition_check_timeout_budget_exceeded" }
        end
        candidates = inputs.fetch(page.id, []) + inputs.fetch(page.url, [])
        if candidates.length > 1
          next { webpage_id: page.id, url: page.url, status: "inconclusive", reason: "duplicate_fetch_evidence" }
        end
        input = candidates.first || {}
        if input.present? && input[:url] != page.url
          next { webpage_id: page.id, url: page.url, status: "inconclusive", reason: "fetch_evidence_identity_mismatch" }
        end
        if input[:fetch_status] != "passed"
          next { webpage_id: page.id, url: page.url, status: "blocked_by_fetch", reason: input[:fetch_reason] || "paired_snapshot_missing" }
        end
        legacy, condenser = snapshot_reader ? snapshot_reader.call(input) : input.values_at(:legacy_html, :condenser_html)
        if legacy.blank? || condenser.blank?
          next { webpage_id: page.id, url: page.url, status: "inconclusive", reason: "paired_snapshot_missing" }
        end
        event = page.rdfs_class.name == "Event"
        required = required_event_fields&.fetch(page.id, nil) ||
          (event ? Webpage.publishable_required_property_labels.index_with { [] } : {})
        individual_source_ids = required.values.flatten
        # Candidate lookup may be shared by class/language, but effective selection
        # is specific to this page. Manual values and pending counterpart evidence
        # are not operational DSL obligations.
        candidates = source_lookup.call(page)
        sources = Statements::RefreshWebpageStatementsService.operational_sources_for_webpage(page,
          default_language: website.default_language, sources: candidates)
        protected_fields = event ? protected_manual_fields(page, candidates) : {}
        protected_ids = protected_fields.values.flatten
        interrupted = false
        unavailable = []
        secondary = input[:optional_fetch]
        primary_sources, optional_sources = sources.partition { |source| !secondary || !Array(secondary[:source_ids]).include?(source.id) }
        groups = [[primary_sources, legacy, condenser, "primary"]]
        if optional_sources.any?
          pair = if secondary[:fetch_status] == "passed"
            snapshot_reader ? snapshot_reader.call(secondary) : secondary.values_at(:legacy_html, :condenser_html)
          end
          if pair && pair.all?(&:present?)
            groups << [optional_sources, *pair, "optional_rendered"]
          else
            unavailable = optional_sources.map do |source|
              { source_id: source.id, property_id: source.property_id, property_label: source.property.label,
                language: source.language, webpage_id: page.id, webpage_url: page.url, source: source.property.label,
                core_field: event && Events::ResourcePublishability::REQUIRED_LABELS.include?(source.property.label),
                severity: "unverified", verdict: ACQUISITION_UNVERIFIED, acquisition_profile: "optional_rendered",
                acquisition_reason: secondary[:fetch_reason] == "ok" ? "paired_snapshot_missing" : secondary[:fetch_reason] }
            end
          end
        end
        compared = []
        groups.each do |group, left, right, role|
          next if group.empty?
          begin
            result = comparator.new(website: website, webpage: page, legacy_html: left,
              condenser_html: right, sources: group, refresh_helper: refresh_helper,
              before_reconciliation: true, individual_source_ids: group.map(&:id), stop_requested: stop_requested).compare_statements
            compared.concat(result.artifacts.map { |entry| entry.merge(acquisition_profile: role) })
          rescue MigrationComparator::BudgetExceeded => error
            interrupted = true
            compared.concat(Array(error.artifacts).map { |entry| entry.merge(acquisition_profile: role) })
            break
          end
        end
        entries = compared.map do |artifact|
          required_sources = required[artifact[:property_label]]
          required_on_page = required_sources && (required_sources.empty? || required_sources.include?(artifact[:source_id]))
          critical = event && Events::ResourcePublishability::REQUIRED_LABELS.include?(artifact[:property_label])
          verdict = if required_on_page && artifact[:verdict] == MigrationComparator::MATCH && artifact[:condenser].nil?
            MigrationComparator::MISSING_STATEMENT
          else
            artifact[:verdict]
          end
          unverified = MigrationComparator.shared_extraction_failure?(artifact) || MigrationComparator.reconciliation_failure?(artifact)
          artifact.merge(verdict: verdict, webpage_id: page.id, webpage_url: page.url, source: artifact[:property_label],
            core_field: critical, severity: unverified ? "unverified" : ((critical || strict) ? "blocker" : "warning"))
        end
        comparison_count += entries.length
        entries.each do |entry|
          if compact_evidence
            accumulate_timing(timings, entry)
            artifacts << compact_artifact(entry) if entry[:verdict] != MigrationComparator::MATCH
          else
            artifacts << entry
          end
        end
        artifacts.concat(unavailable)
        uncovered = (required.keys - (entries.pluck(:property_label) | protected_fields.keys)).any? ||
          (individual_source_ids - (entries.pluck(:source_id) | protected_ids)).any?
        unsupported = entries.any? { |entry| unsupported_fetch?(entry) }
        outcome = if interrupted
          { url: page.url, status: "inconclusive", reason: "transition_check_timeout_budget_exceeded" }
        elsif entries.any? { |entry| MigrationComparator.reconciliation_failure?(entry) }
          { url: page.url, status: "inconclusive", reason: "reconciliation_inconclusive" }
        elsif unavailable.any?
          { url: page.url, status: "inconclusive", reason: "optional_acquisition_inconclusive" }
        elsif entries.empty? || uncovered || unsupported
          { url: page.url, status: "inconclusive", reason: "paired_extraction_inconclusive" }
        elsif entries.any? { |entry| entry[:severity] == "blocker" && entry[:verdict] != MigrationComparator::MATCH }
          { url: page.url, status: "failed", reason: strict ? "strict_statement_parity_failed" : "critical_statement_parity_failed" }
        elsif entries.any? { |entry| MigrationComparator.shared_extraction_failure?(entry) }
          { url: page.url, status: "unverified", reason: "shared_extraction_failure" }
        elsif entries.any? { |entry| entry[:verdict] != MigrationComparator::MATCH }
          { url: page.url, status: "warning", reason: "optional_statement_parity_warning" }
        else
          { url: page.url, status: "passed", reason: "paired_statements_match" }
        end
        # Protected saved coverage is not an executed comparison. Never add it
        # to the parity artifacts or increment the comparison denominator.
        outcome[:webpage_id] = page.id
        outcome[:protected_manual_fields] = protected_fields if protected_fields.any?
        if secondary
          outcome[:compared_source_count] = entries.length
          outcome[:unverified_acquisition_source_ids] = unavailable.pluck(:source_id) if unavailable.any?
        end
        outcome
      end
      progress&.call(webpages.length, webpages.length, timings)
      summarize(rows: rows, artifacts: artifacts, comparison_count: comparison_count, timings: timings, strict: strict)
    end

    def self.summarize(rows:, artifacts:, comparison_count:, timings:, strict:)
      critical, optional = artifacts.reject do |entry|
        entry[:verdict].in?([MigrationComparator::MATCH, ACQUISITION_UNVERIFIED]) || MigrationComparator.shared_extraction_failure?(entry) ||
          unsupported_fetch?(entry) || MigrationComparator.reconciliation_failure?(entry)
      end
        .partition { |entry| entry[:severity] == "blocker" }
      state, reason = if rows.any? && rows.all? { |row| row[:status] == "blocked_by_fetch" }
        [:pending, "fetch_failed_before_statement_refresh"]
      elsif rows.any? { |row| row[:status] == "blocked_by_fetch" }
        [:pending, "partial_fetch_failed_before_statement_refresh"]
      elsif rows.any? { |row| row[:reason] == "transition_check_timeout_budget_exceeded" }
        [:pending, "transition_check_timeout_budget_exceeded"]
      elsif rows.any? { |row| row[:reason] == "reconciliation_inconclusive" }
        [:pending, "reconciliation_inconclusive"]
      elsif rows.any? { |row| row[:reason] == "optional_acquisition_inconclusive" }
        [:pending, "optional_acquisition_inconclusive"]
      elsif rows.empty? || rows.any? { |row| row[:status] == "inconclusive" }
        [:pending, "paired_extraction_inconclusive"]
      elsif rows.any? { |row| row[:status] == "unverified" }
        [:pending, "shared_extraction_failure"]
      elsif rows.any? { |row| row[:status] == "failed" }
        [:failed, "critical_statement_parity_failed"]
      elsif rows.any? { |row| row[:status] == "warning" }
        [:warning, "optional_statement_parity_warning"]
      else
        [:checked, "paired_statements_match"]
      end
      # A known critical failure cannot be hidden by incomplete coverage elsewhere.
      state, reason = :failed, (strict ? "strict_statement_parity_failed" : "critical_statement_parity_failed") if critical.any?
      Result.new(status: state, reason: reason, artifacts: artifacts, url_results: rows,
        critical_failures: critical, optional_failures: optional, comparison_count: comparison_count, timings: timings,
        slowest_sources: timings.values.sort_by { |row| -(row[:extraction_ms] + row[:formatting_ms]) }.first(10).map do |row|
          row.merge(extraction_ms: row[:extraction_ms].round(2), formatting_ms: row[:formatting_ms].round(2))
        end)
    end

    def self.protected_manual_fields(page, candidates)
      ids = page.statements.where(source_id: candidates.map(&:id), selected_individual: true, manual: true).pluck(:source_id)
      return {} if ids.empty?

      usable = Events::ResourcePublishability.new(Webpage.where(id: page.id)).usable_fields_by_page.fetch(page.id, {})
      usable.transform_values { |source_ids| source_ids & ids }.reject { |_, source_ids| source_ids.empty? }
    end

    def self.accumulate_timing(timings, entry)
      row = timings[entry[:source_id]] ||= { source_id: entry[:source_id], field: entry[:property_label], executions: 0,
        extraction_ms: 0.0, formatting_ms: 0.0 }
      entry[:timing].to_h.each_value do |side|
        next unless side

        row[:executions] += 1
        row[:extraction_ms] += side[:extraction_ms].to_f
        row[:formatting_ms] += side[:formatting_ms].to_f
      end
    end

    def self.compact_artifact(entry)
      compact = entry.except(:timing)
      %i[legacy condenser].each do |side|
        value = entry[side]
        encoded = value.to_json
        if encoded.bytesize > DIAGNOSTIC_BYTES
          compact[side] = { preview: encoded.byteslice(0, DIAGNOSTIC_BYTES).scrub, sha256: Digest::SHA256.hexdigest(encoded),
            json_bytes: encoded.bytesize }
        end
        error_key = :"#{side}_error"
        error = entry[error_key]
        message = error&.[]("error")
        if message.is_a?(String) && message.bytesize > DIAGNOSTIC_BYTES
          compact[error_key] = error.merge("error" => "#{message.byteslice(0, DIAGNOSTIC_BYTES).scrub}… (SHA-256 #{Digest::SHA256.hexdigest(message)})")
        end
      end
      compact
    end

    def self.unsupported_fetch?(entry)
      lookup_error_types(entry).any? { |type| type.include?("FetchUnsupported") }
    end

    def self.lookup_error_types(entry)
      entry.values_at(:legacy_error, :condenser_error).compact.map { |error| error.to_h["error_type"].to_s }
    end

    private_class_method :protected_manual_fields, :accumulate_timing, :compact_artifact, :unsupported_fetch?, :lookup_error_types
  end
end
