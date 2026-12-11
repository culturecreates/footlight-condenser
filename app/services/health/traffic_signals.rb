module Health
  # Attention states for the three compact indicators. Use the same recorded
  # measurement and finding contract as the assessment JSON. These are not a
  # site-wide certification or an alternative Health score.
  module TrafficSignals
    def self.call(report)
      measures = report[:measurements] || {}
      coverage = measures["discovery.configured_urls_acquired"] || {}
      readiness = measures["events.saved_requirements"] || {}
      age = measures["extraction.outside_age_target"] || {}
      revision = measures["extraction.predates_source_update"] || {}
      dimensions = report[:dimensions] || {}
      findings = Array(report[:findings])
      issues = Array(report[:operational_issues])

      existence = severity(findings, "coverage")
      if existence == "neutral" && positive_observation?(coverage) &&
          coverage[:numerator] == coverage[:denominator] && coverage[:currency] == "current"
        existence = "good"
      end
      if issues.any? { |issue| issue[:code].in?(%w[missing_resource_list_language no_resource_list]) }
        existence = "caution" unless existence == "danger"
      end

      validity = severity(findings, "correctness")
      if validity == "neutral" && positive_observation?(readiness) && readiness[:numerator] == readiness[:denominator] &&
          dimensions.dig("correctness", :state) == "observed"
        validity = "good"
      end

      freshness = if age[:numerator].to_i.positive? || revision[:numerator].to_i.positive?
        "caution"
      elsif positive_observation?(age) && age[:numerator] == 0
        "good"
      else
        "neutral"
      end
      { existence: existence, validity: validity, freshness: freshness }
    end

    def self.positive_observation?(measure)
      measure[:state] == "observed" && measure[:complete_scope] && measure[:denominator].to_i.positive? && !measure[:numerator].nil?
    end
    private_class_method :positive_observation?

    def self.severity(findings, dimension)
      signs = findings.select { |item| item[:dimension] == dimension }.map { |item| item[:sign] }
      return "danger" if signs.any? { |sign| %w[stop danger].include?(sign) }
      return "caution" if signs.include?("caution")

      "neutral"
    end
    private_class_method :severity
  end
end
