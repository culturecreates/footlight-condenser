module Health
  # Registry of count definitions shared by current assessments and future
  # baselines/snapshots. A count is not a health verdict. Evidence state and
  # observation currency are independent; unknown is never a fabricated zero.
  module Measurement
    DEFINITIONS = {
      "events.temporal_resolution" => {
        population: "inspected_identity_resolved_events", unit: "rdf_identities",
        basis: "saved_selected_dates_and_lifecycle_evidence",
        evidence_sources: %w[Webpage Statement ResourceListExclusion ResourceListCapture]
      },
      "events.saved_requirements" => {
        population: "inspected_current_identity_resolved_events", unit: "rdf_identities",
        basis: "saved_publication_requirements",
        evidence_sources: %w[Webpage Statement ResourceListExclusion ResourceListCapture]
      },
      "discovery.configured_urls_acquired" => {
        population: "eligible_urls_in_last_verified_comparable_configured_capture", unit: "source_urls",
        basis: "configured_capture_and_saved_acquisition",
        evidence_sources: %w[ResourceListCapture Webpage ResourceListExclusion Statement]
      },
      "extraction.outside_age_target" => {
        population: "selected_nonmanual_own_source_statements_on_inspected_event_webpages", unit: "statements",
        basis: "saved_extraction_timestamp_and_configured_age_target",
        evidence_sources: %w[Statement Source Website]
      },
      "extraction.predates_source_update" => {
        population: "selected_nonmanual_own_source_statements_on_inspected_event_webpages_with_both_timestamps", unit: "statements",
        basis: "saved_extraction_and_source_updated_at_comparison",
        evidence_sources: %w[Statement Source]
      }
    }.transform_values { |definition| definition.merge(definition_version: 1).freeze }.tap do |definitions|
      %w[discovery.configured_urls_acquired extraction.outside_age_target extraction.predates_source_update].each do |key|
        definitions[key] = definitions.fetch(key).merge(definition_version: 2).freeze
      end
    end.freeze

    def self.count(key:, evidence:, numerator:, denominator:, details: {}, observed_at: nil,
      evidence_refs: [], currency: "unverified", configuration_comparable: nil, applicable: true, complete_scope: evidence.complete_sample?)
      definition = DEFINITIONS.fetch(key)
      state = if !applicable
        "not_applicable"
      elsif numerator.nil? || denominator.nil?
        "unverified"
      elsif !complete_scope
        "partial"
      elsif denominator.zero?
        "not_applicable"
      else
        "observed"
      end
      { key: key, **definition,
        scope: { website_id: evidence.website.id, webpage_id: evidence.webpage&.id },
        value: numerator, numerator: numerator, denominator: denominator,
        ratio: numerator && denominator&.positive? ? numerator.fdiv(denominator) : nil,
        state: state, applicable: applicable, complete_scope: complete_scope,
        assessed_at: evidence.as_of.iso8601(6), observed_at: observed_at&.iso8601(6),
        currency: currency, evidence_refs: evidence_refs, configuration_comparable: configuration_comparable,
        discovery_configuration_digest: evidence.configuration_digest, details: details }
    end
  end
end
