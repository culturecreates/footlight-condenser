module Distillator
  class TransitionStatus
    CHECK_RESULTS = %i[passed warning failed missing stale not_evaluated blocked_by_fetch inconclusive].freeze
    STATUSES = %i[ready review blocked not_checked].freeze
    SAFETY_LEVELS = %i[safe review unsafe unknown].freeze
    CONFIDENCE_LEVELS = %i[high medium low not_checked].freeze

    Result = Struct.new(
      :status,
      :safety,
      :confidence,
      :fetch,
      :statements,
      :export,
      :checks,
      :activation_recommendation,
      :evidence_statuses,
      :blockers,
      :warnings,
      :last_checked,
      :readiness_label,
      :severity,
      :primary_blocker,
      :primary_action,
      :review_activation_eligible,
      :manual_review_required,
      :review_needed_fields,
      :comparison_policy,
      keyword_init: true
    )

    READINESS_LABELS = {
      blocked: "Blocked",
      review: "Needs review",
      ready: "Ready",
      not_checked: "Not checked"
    }.freeze

    STATUS_SEVERITIES = {
      blocked: "high",
      review: "medium",
      ready: "ok",
      not_checked: "unknown"
    }.freeze

    def self.call(...)
      new(...).call
    end

    # A read-only historical comparison is distinct from current activation
    # readiness. It must not inherit another run's state or a later cache fetch.
    def self.for_completed_run(website:, run:)
      raise ArgumentError, "A completed run is required" unless run

      new(website: website, completed_run: run).call
    end

    def self.cache_fetch_failed?(cache)
      new(website: nil, cache: cache).cache_fetch_failed?
    end

    def initialize(website:, cache: nil, evidence_by_kind: nil, now: Time.current, completed_run: nil, current_run: :latest)
      if completed_run && (completed_run.website_id != website.id || completed_run.status != "completed" || !completed_run.completed_at)
        raise ArgumentError, "Comparison snapshots require a completed run belonging to this website"
      end
      @website = website
      @completed_run = completed_run
      @current_run = current_run
      @cache = completed_run ? nil : cache
      @evidence_by_kind = completed_run ? completed_run.transition_evidences.index_by(&:check_kind) : evidence_by_kind
      @now = completed_run&.completed_at || now
    end

    def cache_fetch_failed?
      cache.present? && fetch_failed?
    end

    def call
      Result.new(
        status: overall_status,
        safety: safety,
        confidence: confidence,
        fetch: fetch_status,
        statements: statements_status,
        export: export_status,
        checks: checks,
        activation_recommendation: activation_recommendation,
        evidence_statuses: evidence_statuses,
        blockers: blockers,
        warnings: warnings,
        last_checked: last_checked,
        readiness_label: readiness_label,
        severity: severity,
        primary_blocker: primary_blocker,
        primary_action: primary_action,
        review_activation_eligible: review_activation_eligible?,
        manual_review_required: manual_review_required?,
        review_needed_fields: review_needed_fields,
        comparison_policy: comparison_policy
      )
    end

    def readiness_label
      READINESS_LABELS.fetch(overall_status, READINESS_LABELS.fetch(:not_checked))
    end

    def severity
      STATUS_SEVERITIES.fetch(overall_status, STATUS_SEVERITIES.fetch(:not_checked))
    end

    def primary_blocker
      primary_blocker_reason.presence || blockers.first || warnings.first
    end

    def primary_action
      activation_next_action
    end

    private

    attr_reader :website, :cache, :now

    def overall_status
      case safety
      when :unsafe
        :blocked
      when :review
        :review
      when :safe
        :ready
      else
        :not_checked
      end
    end

    def safety
      return :unknown unless cache.present? || any_evidence_present?
      return :unsafe if blockers.any?
      return :review if warnings.any?

      :safe
    end

    def run_blocker
      return if @completed_run
      return unless website.respond_to?(:transition_run_blocker)

      return @run_blocker if defined?(@run_blocker)

      @run_blocker = @current_run == :latest ? website.transition_run_blocker : website.transition_run_blocker(@current_run)
    end

    def confidence
      return :not_checked unless cache.present? || any_evidence_present?
      return :low if run_blocker.present? || fetch_status == :failed
      return :low if review_needed_difference? || legacy_lookup_missing_config? || legacy_lookup_unreachable? || legacy_lookup_body_omitted?
      return :low if cache_compare_unknown?
      return :low if [fetch_status, statements_status, export_status].any? { |status| %i[missing stale inconclusive not_evaluated blocked_by_fetch].include?(status) }
      return :medium if statements_status == :warning

      :high
    end

    def blockers
      reasons = []
      reasons << run_blocker if run_blocker.present?
      evidence = fetch_parity_evidence
      if evidence&.details&.dig("event_inventory", "status") == "active_event_scope" && evidence.detail_reason == "no_representative_webpages"
        reasons << "No active publishable event pages with public URLs are available."
      end
      reasons << fetch_failure_blocker if fetch_status == :failed
      reasons << "Cannot activate yet: optional acquisition comparison is incomplete." if optional_acquisition_inconclusive?(fetch_parity_evidence)
      reasons << "Cannot activate yet: fetch check is stale." if fetch_status == :stale && lavitrine_pipeline?
      reasons << "Cannot activate yet: statements check failed." if statements_status == :failed
      reasons << "Cannot activate yet: statements could not be evaluated until fetch/cache is fixed." if statements_status == :not_evaluated && fetch_status != :failed
      reasons << "Cannot activate yet: #{inconclusive_statement_reason}" if statements_status == :inconclusive
      reasons << "Cannot activate yet: statements check is missing." if lavitrine_pipeline? && statements_status == :missing
      reasons << "Cannot activate yet: statements check is stale." if lavitrine_pipeline? && statements_status == :stale
      reasons << "Cannot activate yet: export check failed." if export_status == :failed
      reasons << "Cannot activate yet: export comparison could not be evaluated until fetch/cache is fixed." if export_status == :blocked_by_fetch && fetch_status != :failed
      reasons << "Cannot activate yet: export check is inconclusive." if export_status == :inconclusive
      reasons << "Cannot activate yet: export check is missing." if lavitrine_pipeline? && export_status == :missing
      reasons << "Cannot activate yet: export check is stale." if lavitrine_pipeline? && export_status == :stale
      reasons.uniq
    end

    def warnings
      reasons = []
      reasons << legacy_lookup_warning if legacy_lookup_warning.present?
      reasons << "Needs review: Condenser and Wringer differ in fields that need manual verification." if review_needed_difference?
      reasons << "Needs review: Condenser and Wringer comparison is still inconclusive." if cache_compare_unknown?
      reasons << "Needs review: fetch check is stale." if fetch_status == :stale && !lavitrine_pipeline?
      reasons << "Needs review: statements check is missing." if !lavitrine_pipeline? && statements_status == :missing
      reasons << "Needs review: statements check is stale." if !lavitrine_pipeline? && statements_status == :stale
      reasons << "Needs review: #{inconclusive_statement_reason}" if !lavitrine_pipeline? && statements_status == :inconclusive
      reasons << optional_statement_warning if optional_statement_warning.present?
      reasons << "Needs review: export check is missing." if !lavitrine_pipeline? && export_status == :missing
      reasons << "Needs review: export check is stale." if !lavitrine_pipeline? && export_status == :stale
      reasons << "Needs review: export check is inconclusive." if !lavitrine_pipeline? && export_status == :inconclusive
      reasons << "Needs review: export check is stale." if export_status == :stale && export_diff_evidence&.export_diff_accepted?
      # Redirect observations are shown in diagnostics. Actual fetch failures
      # and known destination differences are evaluated by the paired check.
      reasons << "Needs review: latest successful refresh is stale." if stale_successful_refresh?
      reasons.uniq
    end

    def fetch_status
      evidence = fetch_parity_evidence
      if evidence.present? && cache.present? && cache.scrape_date.present? && cache.scrape_date > evidence.checked_at &&
          fetch_failed? && !archived_event_fetch?
        return :failed
      end
      return fetch_status_from_evidence(evidence) if evidence.present?
      return :missing unless cache.present?
      return :failed if fetch_failed?
      return :stale if fetch_evidence_stale?

      :passed
    end

    def archived_event_fetch?
      return false unless website && cache.normalized_url.present?

      url = cache.normalized_url
      aliases = [url, url.end_with?("/") ? url.delete_suffix("/") : "#{url}/"]
      matching = website.webpages.event_pages.where(url: aliases)
      matching.archived(now).exists? && !matching.active(now).exists?
    end

    def statements_status
      evidence = statement_delta_evidence
      return :missing if lavitrine_pipeline? && !evidence.present?
      return signal_status("statement_count_delta_acceptable") unless evidence.present?
      return :not_evaluated if fetch_prevented_statement_refresh?(evidence)
      return :inconclusive if partial_fetch_prevented_statement_refresh?(evidence)
      return :inconclusive if incomplete_reconciliation?(evidence)
      return :inconclusive if no_selected_statements?(evidence)
      return :inconclusive if evidence.status == "pending" && (shared_extraction_failure?(evidence) || optional_acquisition_inconclusive?(evidence))
      return :missing if evidence.status.to_s == "pending"
      return :warning if evidence.status.to_s == "warning" || optional_statement_warning_evidence?(evidence)
      return :failed if evidence.status.to_s.in?(%w[failed blocked rejected]) || evidence.acceptable_statement_delta? == false
      return :stale if evidence.checked_at < now - evidence_stale_after
      return :passed if evidence.acceptable_statement_delta?

      :missing
    end

    def export_status
      evidence = export_diff_evidence
      return :missing if lavitrine_pipeline? && !evidence.present?
      return export_status_from_cache unless evidence.present?
      return :blocked_by_fetch if fetch_prevented_export_comparison?(evidence)
      return :inconclusive if partial_fetch_prevented_export_comparison?(evidence)
      return :inconclusive if export_diff_not_available?(evidence)
      return :missing if evidence.status.to_s == "pending"
      return :failed if evidence.status.to_s.in?(%w[failed blocked rejected]) || explicit_false?(evidence.export_diff_checked)
      return :stale if export_evidence_stale?(evidence)
      return :passed if evidence.export_diff_satisfied?

      :missing
    end

    def signal_status(signal_key)
      value = signal(signal_key)
      return :missing if value.nil? || value.to_s == ""
      return :failed if explicit_false?(value)

      :passed
    end

    def fetch_status_from_evidence(evidence)
      return :inconclusive if evidence.status == "pending" && optional_acquisition_inconclusive?(evidence)
      return :missing if evidence.status.to_s == "pending"
      return :failed if evidence.status.to_s.in?(%w[failed blocked rejected])
      return :stale if evidence.checked_at < now - evidence_stale_after
      return :passed if evidence.status.to_s.in?(%w[checked accepted warning])

      :missing
    end

    def export_status_from_cache
      return :missing unless cache.present?

      status = signal("export_diff_status").to_s
      checked = signal("export_diff_checked")
      accepted = signal("export_diff_accepted")
      return :failed if %w[failed blocked rejected].include?(status)
      return :passed if truthy?(checked) || truthy?(accepted) || %w[checked accepted].include?(status)

      :missing
    end

    def fetch_failed?
      latest_attempt_failed? || transport_failed? || content_failed? || blocking_issue? || last_good_preserved_failure?
    end

    def latest_attempt_failed?
      %w[blocked network_failed attempt_failed content_rejected empty_body preserved_after_failure].include?(cache.health_status.to_s)
    end

    def transport_failed?
      explicit_false?(signal("transport_success")) || cache.network_status.to_s == "failed"
    end

    def content_failed?
      explicit_false?(signal("content_success"))
    end

    def blocking_issue?
      cache.primary_issue_severity.to_s.in?(Distillator::WringerIssueSet::BLOCKING_SEVERITIES) ||
        Distillator::WringerIssueSet.reported_blocking_key(cache.signals).present? ||
        signal("policy_action") == "abort_update"
    end

    def last_good_preserved_failure?
      truthy?(signal("last_good_preserved_failure"))
    end

    def fetch_evidence_stale?
      return false unless cache&.successful_refresh.present?

      cache.successful_refresh < now - evidence_stale_after
    end

    def stale_successful_refresh?
      fetch_evidence_stale?
    end

    def export_evidence_stale?(evidence)
      threshold = evidence.export_diff_accepted? ? Distillator::PromotionReadiness::EXPORT_DIFF_STALE_AFTER : evidence_stale_after
      evidence.checked_at < now - threshold
    end

    def evidence_stale_after
      lavitrine_pipeline? ? Distillator::PromotionReadiness::LAVITRINE_EVIDENCE_STALE_AFTER : Distillator::PromotionReadiness::EVIDENCE_STALE_AFTER
    end

    def last_checked
      times = [cache&.scrape_date, cache&.successful_refresh]
      times.concat(evidence_by_kind.values.compact.map(&:checked_at))
      times.compact.max
    end

    def any_evidence_present?
      evidence_by_kind.values.any?(&:present?)
    end

    def evidence_statuses
      {
        "fetch_parity" => transition_evidence_status(fetch_parity_evidence),
        "statement_delta" => transition_evidence_status(statement_delta_evidence),
        "export_diff" => transition_evidence_status(export_diff_evidence)
      }
    end

    def checks
      [
        {
          key: "fetch_diagnostic",
          label: "Fresh fetch parity",
          state: fetch_status,
          role: "prerequisite"
        },
        {
          key: "statement_equivalence",
          label: "Statement equivalence",
          state: statements_status,
          role: "gate"
        },
        {
          key: "export_confirmation",
          label: "Export serializer compatibility",
          state: export_status,
          role: "confirmation"
        }
      ]
    end

    def activation_recommendation
      {
        label: activation_label,
        reason: activation_reason,
        next_action: activation_next_action
      }
    end

    def activation_label
      readiness_label
    end

    def activation_reason
      return primary_blocker if primary_blocker.present?
      return "All sampled transition checks are currently passing." if overall_status == :ready

      "Run the transition batch check to record current sampled evidence."
    end

    def activation_next_action
      return fetch_failure_next_action if fetch_status == :failed
      return "Run a new transition batch check and wait for all phases to finish." if run_blocker.present?
      return "Configure the Wringer endpoint for staging, then rerun the transition batch check." if legacy_lookup_missing_config?
      return "Fix the legacy Wringer endpoint, then rerun the transition batch check." if legacy_lookup_unreachable?
      return "Verify the legacy Wringer body endpoint or compare using the legacy inspection link." if legacy_lookup_body_omitted?
      return "Review the checklist, then activate with a recorded reason." if review_activation_eligible?
      return "Review the unknown comparison results, then rerun the transition batch check if needed." if cache_compare_unknown?
      return "Review the parity differences, then rerun the transition batch check if needed." if review_needed_difference?
      return "Review the optional statement refresh warnings before activating." if statements_status == :warning
      return "Review the Artsdata reconciliation errors and retry the transition check." if incomplete_reconciliation?(statement_delta_evidence)
      return "Verify selected sources/statements for the sampled webpages." if statements_status == :inconclusive
      return "Fix the blocking check, then rerun the transition batch check." if blockers.any?
      return "Review the warning and rerun the transition batch check if needed." if warnings.any?
      return "Promote to active when you are satisfied with the evidence." if overall_status == :ready

      "Run the transition batch check to record current sampled evidence."
    end

    def transition_evidence_status(evidence)
      return :missing unless evidence.present?
      return :not_evaluated if fetch_prevented_statement_refresh?(evidence)
      return :blocked_by_fetch if fetch_prevented_export_comparison?(evidence)
      return :inconclusive if partial_fetch_prevented_statement_refresh?(evidence) || partial_fetch_prevented_export_comparison?(evidence)
      return :inconclusive if no_selected_statements?(evidence) || export_diff_not_available?(evidence) || incomplete_reconciliation?(evidence) || optional_acquisition_inconclusive?(evidence)
      return :missing if evidence.status.to_s == "pending"
      return :warning if evidence.status.to_s == "warning"
      return :failed if evidence.status.to_s.in?(%w[failed blocked rejected])
      return :stale if evidence.checked_at < now - evidence_stale_after

      :checked
    end

    def evidence_by_kind
      @evidence_by_kind ||= website.respond_to?(:latest_transition_evidences_by_kind) ? website.latest_transition_evidences_by_kind : {}
    end

    def fetch_parity_evidence
      evidence_by_kind["fetch_parity"]
    end

    def statement_delta_evidence
      evidence_by_kind["statement_delta"]
    end

    def export_diff_evidence
      evidence_by_kind["export_diff"]
    end

    def lavitrine_pipeline?
      return @lavitrine_pipeline if defined?(@lavitrine_pipeline)

      @lavitrine_pipeline = website.respond_to?(:lavitrine_pipeline?) && website.lavitrine_pipeline?
    end

    def signal(key)
      return nil unless cache.present?

      signals = (cache.signals || {}).to_h
      return signals[key.to_s] if signals.key?(key.to_s)
      return signals[key.to_sym] if signals.key?(key.to_sym)

      nil
    end

    def truthy?(value)
      value == true || value.to_s == "true" || value.to_s == "1"
    end

    def explicit_false?(value)
      value == false || value.to_s == "false" || value.to_s == "0"
    end

    def legacy_lookup_warning
      return "Needs review: legacy Wringer endpoint is not configured for this environment." if legacy_lookup_missing_config?
      return "Needs review: legacy Wringer lookup failed during the latest transition batch check." if legacy_lookup_unreachable?
      return "Needs review: legacy Wringer body was omitted from the comparison endpoint." if legacy_lookup_body_omitted?

      nil
    end

    def legacy_lookup_missing_config?
      fetch_parity_evidence&.detail_reason == "legacy_lookup_missing_config"
    end

    def legacy_lookup_unreachable?
      fetch_parity_evidence&.detail_reason == "legacy_lookup_unreachable"
    end

    def legacy_lookup_body_omitted?
      fetch_parity_evidence&.detail_reason == "legacy_lookup_body_omitted"
    end

    def review_needed_difference?
      fetch_parity_evidence&.detail_reason == "review_needed_difference"
    end

    def cache_compare_unknown?
      fetch_parity_evidence&.detail_reason == "cache_compare_unknown"
    end

    def review_activation_eligible?
      overall_status == :review &&
        blockers.blank? &&
        fetch_status == :passed &&
        statements_status == :passed &&
        export_status == :passed &&
        review_needed_difference?
    end

    def manual_review_required?
      overall_status == :review &&
        blockers.blank? &&
        fetch_status == :passed &&
        statements_status == :passed &&
        export_status == :passed &&
        legacy_lookup_body_omitted?
    end

    def review_needed_fields
      Array(fetch_parity_evidence&.details.to_h&.dig("compare_summary", "review_needed_diffs") ||
        fetch_parity_evidence&.details.to_h&.dig(:compare_summary, :review_needed_diffs)).map(&:to_s)
    end

    def comparison_policy
      fetch_parity_evidence&.details.to_h&.[]("comparison_policy") ||
        fetch_parity_evidence&.details.to_h&.[](:comparison_policy) ||
        "operator"
    end

    def primary_blocker_reason
      return fetch_failure_blocker if fetch_status == :failed
      return "Cannot activate yet: fetch check is stale." if fetch_status == :stale && lavitrine_pipeline?
      return "Cannot activate yet: statements could not be evaluated until fetch/cache is fixed." if statements_status == :not_evaluated
      return "Cannot activate yet: #{inconclusive_statement_reason}" if statements_status == :inconclusive
      return "Cannot activate yet: statements check failed." if statements_status == :failed
      return "Cannot activate yet: export comparison could not be evaluated until fetch/cache is fixed." if export_status == :blocked_by_fetch
      return "Cannot activate yet: export check is inconclusive." if export_status == :inconclusive
      return "Cannot activate yet: export check failed." if export_status == :failed
    end

    def fetch_failure_blocker
      return "Cannot activate yet: cache comparison failed." if cache_compare_failure?
      return "Cannot activate yet: cache comparison is missing." if cache_compare_missing?
      return "Cannot activate yet: cache comparison is inconclusive." if cache_compare_unknown?

      "Cannot activate yet: fetch check failed."
    end

    def fetch_failure_next_action
      return "Review the compare page for the affected URLs, then rerun the transition batch check." if cache_compare_failure?
      return "Re-run the comparison for the affected URLs, then rerun the transition batch check." if cache_compare_missing? || cache_compare_unknown?

      "Fix fetch/cache first, then rerun the transition batch check."
    end

    def cache_compare_failure?
      fetch_parity_evidence&.detail_reason == "cache_compare_blocking_regression"
    end

    def cache_compare_missing?
      fetch_parity_evidence&.detail_reason == "cache_compare_missing"
    end

    def evidence_reason(evidence)
      evidence&.details.to_h&.[]("reason") || evidence&.details.to_h&.[](:reason)
    end

    def fetch_prevented_statement_refresh?(evidence)
      evidence_reason(evidence) == "fetch_failed_before_statement_refresh"
    end

    def partial_fetch_prevented_statement_refresh?(evidence)
      evidence_reason(evidence).in?(%w[partial_fetch_failed_before_statement_refresh transition_check_timeout_budget_exceeded])
    end

    def no_selected_statements?(evidence)
      evidence_reason(evidence).in?(%w[no_selected_statements paired_extraction_inconclusive])
    end

    def shared_extraction_failure?(evidence)
      evidence_reason(evidence) == "shared_extraction_failure"
    end

    def optional_acquisition_inconclusive?(evidence)
      evidence_reason(evidence) == "optional_acquisition_inconclusive"
    end

    def inconclusive_statement_reason
      return "statements check is inconclusive because Artsdata reconciliation did not complete." if incomplete_reconciliation?(statement_delta_evidence)
      return "statements check is inconclusive due to shared extraction failures." if shared_extraction_failure?(statement_delta_evidence)
      return "statements check is incomplete because an optional acquisition profile was unavailable." if optional_acquisition_inconclusive?(statement_delta_evidence)

      "statements check is inconclusive."
    end

    def incomplete_reconciliation?(evidence)
      evidence_reason(evidence) == "reconciliation_inconclusive"
    end

    def optional_statement_warning
      return unless statements_status == :warning

      return "Critical extracted values match; optional value differences need review." if evidence_reason(statement_delta_evidence) == "optional_statement_parity_warning"

      "Critical statements passed; optional statement refresh warnings need review."
    end

    def optional_statement_warning_evidence?(evidence)
      evidence_reason(evidence).in?(%w[optional_statement_refresh_warning optional_statement_parity_warning]) ||
        (details_count(evidence, "optional_statements_failed_count") > 0 && details_count(evidence, "critical_statements_failed_count").zero?)
    end

    def details_count(evidence, key)
      details = evidence&.details.to_h || {}
      (details[key.to_s] || details[key.to_sym] || 0).to_i
    end

    def fetch_prevented_export_comparison?(evidence)
      evidence_reason(evidence) == "fetch_failed_before_export_comparison"
    end

    def partial_fetch_prevented_export_comparison?(evidence)
      evidence_reason(evidence).in?(%w[partial_fetch_failed_before_export_comparison transition_check_timeout_budget_exceeded])
    end

    def export_diff_not_available?(evidence)
      evidence_reason(evidence) == "export_diff_not_available"
    end
  end
end
