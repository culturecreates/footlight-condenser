module Health
  # Exposure is observed prevalence, not an invented recurrence probability.
  module Risk
    ORDER = { "stop" => 4, "danger" => 3, "caution" => 2, "unverified" => 1, "observed" => 0, "not_applicable" => 0 }.freeze

    def self.finding(code:, dimension:, reason:, impact:, affected:, denominator: nil, integrity: false, links: [], observed_at: nil, unit: "events", exposure_kind: "observed_prevalence")
      denominator = nil unless denominator.to_i.positive?
      exposure = affected.fdiv(denominator) if denominator.to_i.positive?
      priority = exposure && impact * exposure
      { code: code, dimension: dimension, reason: reason, affected: affected, denominator: denominator,
        impact: impact, exposure: exposure, exposure_kind: exposure_kind, unit: unit, likelihood: nil,
        priority: priority, sign: integrity ? "stop" : priority && priority >= 1 ? "danger" : "caution",
        observed_at: observed_at, links: links }
    end
  end
end
