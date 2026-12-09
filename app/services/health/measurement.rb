module Health
  # Additive count contract. Ratios describe the inspected population only.
  module Measurement
    VERSION = 1

    def self.count(key:, evidence:, population:, unit:, numerator:, denominator:, basis:, details: {})
      state = if !evidence.complete_sample?
        "partial"
      elsif denominator.zero?
        "not_applicable"
      else
        "observed"
      end
      { key: key, definition_version: VERSION,
        scope: { website_id: evidence.website.id, webpage_id: evidence.webpage&.id },
        population: population, unit: unit, value: numerator, numerator: numerator, denominator: denominator,
        ratio: denominator.positive? ? numerator.fdiv(denominator) : nil,
        state: state, complete_scope: evidence.complete_sample?, assessed_at: evidence.as_of.iso8601(6),
        observed_at: nil, basis: basis, discovery_configuration_digest: evidence.configuration_digest,
        details: details }
    end
  end
end
