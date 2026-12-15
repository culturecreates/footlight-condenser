module Health
  # Attention state, not a score. Saved completeness cannot certify live
  # source coverage, semantic accuracy or downstream delivery.
  module AssessmentSummary
    def self.call(report)
      issues = Array(report[:operational_issues])
      signs = Array(report[:findings]).map { |finding| finding[:sign] }
      freshness = report.dig(:dimensions, "freshness", :metrics) || {}
      state = if issues.any? { |issue| issue[:state] == "danger" } || signs.any? { |sign| %w[stop danger].include?(sign) }
        "danger"
      elsif issues.any? { |issue| issue[:state] == "caution" } || signs.include?("caution") ||
          freshness[:extraction_age_exceeded_or_missing].to_i.positive? || freshness[:source_changed_since_extraction].to_i.positive?
        "caution"
      else
        "neutral"
      end
      if report[:operational_activity] == "inactive"
        return { state: state == "danger" ? "caution" : state, observed_state: state, operational_obligation: "suspended",
          basis: "saved_evidence", overall_health_verified: false }
      end
      { state: state, basis: "saved_evidence", overall_health_verified: false }
    end
  end
end
