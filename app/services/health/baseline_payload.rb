module Health
  # Allowlisted projection. Do not persist complete assessments, per-resource
  # details, URLs, DSL, Statement values, raw response messages or documents.
  class BaselinePayload
    VERSION = 1
    MEASUREMENT_FIELDS = %i[definition_version numerator denominator state applicable complete_scope observed_at
      currency configuration_comparable evidence_refs].freeze
    PIPELINE_FIELDS = %i[total_saved_event_pages inspected_pages active_event_pages archived_event_pages identity_groups
      pending_identity_groups pending_identity_pages resolved_identity_groups current_resolved_events historical_identity_groups
      unresolved_only_identity_groups current_requirements_met current_requirements_missing current_with_archived_pages
      current_only_archived_pages with_selected_extraction without_selected_extraction].freeze

    def self.settings(website)
      { rollout_mode: website.distillator_mode, qa_copy: website.test_copy_of_website_id.present?,
        monitorable: website.monitorable?, default_language: website.default_language,
        resource_list_language_mode: website.resource_list_language_mode,
        resource_list_pairing_mode: website.resource_list_pairing_mode,
        auto_pair_events: website.auto_pair_events?, exclude_past_events: website.exclude_past_events?,
        schedule_every_days: website.schedule_every_days, schedule_time: website.schedule_time&.strftime("%H:%M:%S") }
    end

    def self.call(website:, assessment:, settings:)
      acquisition = assessment.fetch(:acquisition_observation)
      inventory = TypeInventory.call(website: website, assessment: assessment)
      delivery = if settings[:qa_copy]
        { status: "not_applicable", stages: {} }
      else
        ArtsdataExportEvidence.call(website: website, assessment: assessment)
      end
      { kind: "initial_observed", verified_healthy: false,
        assessment_schema_version: assessment.fetch(:schema_version), settings: settings,
        schedule_observation: assessment[:schedule_observation],
        dimensions: assessment.fetch(:dimensions).transform_values { |dimension| dimension.fetch(:state) },
        confidence: assessment.fetch(:confidence).slice(:inspected_webpages, :scope_webpages, :complete_sample,
          :independent_inventory, :inventory_current, :semantic_accuracy, :artsdata_delivery, :publisher_catalogue_completeness,
          :inventory_evidence),
        publisher_origin_currency: "unverified",
        attention_state: assessment.dig(:summary, :state),
        resource_counts: inventory.fetch(:tabs).to_h { |tab| [tab.fetch(:key), tab.fetch(:count)] },
        cohorts: assessment.fetch(:cohorts),
        event_population: assessment.fetch(:pipeline).slice(*PIPELINE_FIELDS),
        measurements: assessment.fetch(:measurements).transform_values { |measure| measure.slice(*MEASUREMENT_FIELDS) },
        acquisition: acquisition.slice(:basis, :current_origin_health, :events, :resource_lists, :blocked_fetches)
          .transform_values { |value| value.is_a?(Hash) ? value.except(:failed_attempt_breakdown) : value },
        transition: transition_summary(assessment[:transition_observation]),
        delivery: delivery.slice(:status, :registration_message_id, :registered_at, :last_stage_at, :evidence_relation, :truncated)
          .merge(stages: delivery.fetch(:stages).transform_values { |stage| stage.slice(:status, :message_id, :at, :violations) }),
        finding_counts: assessment.fetch(:findings).group_by { |finding| finding.fetch(:sign) }.transform_values(&:size),
        operational_issue_codes: assessment.fetch(:operational_issues).map { |issue| issue.fetch(:code) }.uniq.sort }
    end

    # Keep only aggregate Transition evidence in saved baselines. The live
    # diagnostic projection owns detailed Source/page examples and failures.
    def self.transition_summary(observation)
      return unless observation

      observation.slice(:basis, :latest_run_id, :latest_run_status, :completed_run_id, :completed_at,
        :current_serving_health, :state, :observed_at, :evidence_ref, :run_scope_comparable,
        :comparability, :fresh_both, :selected_webpages, :receipt_coverage_complete,
        :receipt_coverage_basis, :condenser_attempted, :condenser_results_available,
        :wringer_results_available, :paired_results_available).tap do |summary|
        if (attempt = observation[:latest_failed_attempt])
          summary[:latest_failed_attempt] = attempt.slice(:run_id, :status, :phase, :requested_at, :failed_at,
            :comparison_complete, :run_scope_comparable, :newer_than_completed, :latest_requested_run)
        end
      end
    end
  end
end
