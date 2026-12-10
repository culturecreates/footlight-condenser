# frozen_string_literal: true

module Health
  # Explain the existing temporal metric with exact reason populations and
  # bounded representative webpage links. Archive horizon is context only.
  class DateEvidenceFindings
    DATE_GAP_REASONS = %w[no_usable_saved_dates ambiguous_or_unusable_date_evidence].freeze
    MAX_EXAMPLES = 10

    def self.call(evidence:)
      new(evidence).call
    end

    def initialize(evidence)
      @evidence = evidence
    end

    def call
      temporal = @evidence.temporal_resolution
      reasons = @evidence.temporal_reason_groups.transform_values { |keys| describe(keys) }
      gaps = reasons.slice(*DATE_GAP_REASONS).values
      { basis: "saved_temporal_evidence", complete_scope: @evidence.complete_sample?,
        total_identities: temporal[:total], resolved_identities: temporal[:resolved],
        unresolved_identities: temporal[:unresolved], pending_identity_groups: temporal[:pending_identity_groups],
        unresolved_only_date_gaps: gaps.sum { |group| group[:unresolved_only_identities] },
        current_date_gaps: gaps.sum { |group| group[:current_identities] },
        unresolved_only_date_gap_webpages: gaps.sum { |group| group[:unresolved_only_webpages] }, reasons: reasons }
    end

    private

    def describe(keys)
      entries = keys.map do |key|
        members = @evidence.groups.fetch(key)
        in_horizon = members.select { |page| page.archive_date.nil? || page.archive_date > @evidence.as_of }
        { current: @evidence.current.key?(key), in_horizon: in_horizon.any?,
          webpages: members.size, webpage_id: (in_horizon.presence || members).min_by(&:id).id }
      end
      current = entries.count { |entry| entry[:current] }
      in_horizon = entries.count { |entry| entry[:in_horizon] }
      { identities: entries.size, webpages: entries.sum { |entry| entry[:webpages] },
        current_identities: current, unresolved_only_identities: entries.size - current,
        unresolved_only_webpages: entries.reject { |entry| entry[:current] }.sum { |entry| entry[:webpages] },
        at_least_one_in_horizon: in_horizon, exclusively_outside_horizon: entries.size - in_horizon,
        examples: entries.sort_by { |entry| [entry[:current] ? 0 : 1, entry[:in_horizon] ? 0 : 1, entry[:webpage_id]] }.first(MAX_EXAMPLES) }
    end
  end
end
