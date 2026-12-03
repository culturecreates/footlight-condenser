module HealthHelper
  def health_state_label(state)
    { "stop" => "Stop", "danger" => "Danger", "caution" => "Caution", "unverified" => "Unverified",
      "observed" => "Observed", "not_applicable" => "Not applicable" }.fetch(state.to_s, "Unverified")
  end


  # Traffic lights describe saved observations, not live publisher certification.
  # Missing independent evidence never becomes a red failure.
  def health_traffic_state(assessment)
    operational = Array(assessment[:operational_issues])
    signs = Array(assessment[:findings]).map { |finding| finding[:sign] }
    # All confirmed red risks outrank any orange review request, regardless
    # of whether they originate in operational triage or semantic integrity.
    return "danger" if operational.any? { |issue| issue[:state] == "danger" } ||
      signs.any? { |sign| %w[stop danger].include?(sign) }
    return "caution" if operational.any? { |issue| issue[:state] == "caution" } || signs.include?("caution")
    return "caution" if health_traffic_items(assessment).any? { |item| item[:title] == "Freshness / extraction" && item[:state] == "caution" }
    correctness = assessment.dig(:dimensions, "correctness")
    return "neutral" unless correctness && correctness[:state] == "observed"
    "good"
  end

  # Three independent risks: having the expected source records does not prove
  # their values are valid, and valid saved values do not prove they are fresh.
  def health_traffic_items(assessment)
    coverage = assessment.dig(:dimensions, "coverage") || {}
    coverage_metrics = coverage[:metrics] || {}
    expected = coverage_metrics[:expected_source_urls]
    missing = coverage_metrics[:missing_source_urls].to_i
    existence = if assessment.dig(:confidence, :independent_inventory) && !expected.nil?
      { state: missing.positive? ? health_traffic_severity(assessment, "coverage") : "good",
        title: "Existence / acquisition",
        detail: "#{coverage_metrics[:acquired_source_urls]}/#{expected} expected source URLs acquired in the verified configured capture" }
    else
      { state: "caution", title: "Existence / acquisition",
        detail: "Expected source inventory not independently verified; missing Events have not been established" }
    end

    correctness = assessment.dig(:dimensions, "correctness") || {}
    validity_metrics = correctness[:metrics] || {}
    total = validity_metrics[:assessed_current_resolved_events].to_i
    valid = validity_metrics[:publishable_requirements_met].to_i
    validity = if total.positive?
      { state: correctness[:state] == "observed" && valid == total ? "good" : valid < total ? health_traffic_severity(assessment, "correctness") : "neutral",
        title: "Validity / required data",
        detail: "#{valid}/#{total} current Events satisfy saved publication requirements; live semantic correctness not checked" }
    else
      { state: "neutral", title: "Validity / required data", detail: "No current resolved Events available for a saved-data assessment" }
    end

    freshness_metrics = assessment.dig(:dimensions, "freshness", :metrics) || {}
    selected = freshness_metrics[:selected_statements].to_i
    outdated = freshness_metrics[:extraction_age_exceeded_or_missing]
    changed = freshness_metrics[:source_changed_since_extraction].to_i
    freshness = if selected.positive? && !outdated.nil?
      { state: outdated.positive? || changed.positive? ? "caution" : "good",
        title: "Freshness / extraction",
        detail: "#{outdated}/#{selected} selected Statements outside the configured age threshold; source inventory currency is separate" }
    else
      { state: "neutral", title: "Freshness / extraction",
        detail: "No applicable extraction-age measurement; source inventory currency is a separate check" }
    end

    missing_list = Array(assessment[:operational_issues]).find { |issue| issue[:code].in?(%w[missing_resource_list_language no_resource_list]) }
    if missing_list
      existence[:state] = "caution"
      existence[:detail] = missing_list[:summary]
    end
    [existence, validity, freshness]
  end

  def health_traffic_severity(assessment, dimension)
    signs = Array(assessment[:findings]).select { |finding| finding[:dimension] == dimension }.map { |finding| finding[:sign] }
    return "danger" if signs.any? { |sign| %w[stop danger].include?(sign) }
    return "caution" if signs.include?("caution")
    "neutral"
  end

  def health_path_for(website, webpage = nil, **options)
    webpage ? webpage_health_path(webpage, **options) : website_health_path(website, **options)
  end
end
