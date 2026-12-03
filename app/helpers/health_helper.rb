module HealthHelper
  def health_state_label(state)
    { "stop" => "Stop", "danger" => "Danger", "caution" => "Caution", "unverified" => "Unverified",
      "observed" => "Observed", "not_applicable" => "Not applicable" }.fetch(state.to_s, "Unverified")
  end


  # Traffic lights describe saved observations, not live publisher certification.
  # Missing independent evidence is neutral; never turn it into a failure.
  def health_traffic_state(assessment)
    sign = assessment[:findings].first&.dig(:sign)
    return "danger" if %w[stop danger].include?(sign)
    return "caution" if sign == "caution"
    correctness = assessment.dig(:dimensions, "correctness")
    return "neutral" unless correctness && correctness[:state] == "observed"
    "good"
  end

  def health_traffic_items(assessment)
    items = []
    correctness = assessment.dig(:dimensions, "correctness")
    metrics = correctness&.dig(:metrics) || {}
    total = metrics[:assessed_current_resolved_events].to_i
    good = metrics[:publishable_requirements_met].to_i
    if total.positive?
      items << { state: correctness[:state] == "observed" && good == total ? "good" : good < total ? "danger" : "neutral",
        title: "Event requirements", detail: "#{good}/#{total} current Events satisfy saved publication requirements" }
    end

    consistency = assessment.dig(:dimensions, "consistency", :metrics) || {}
    paired = consistency[:bilingual_current_identities_paired]
    if paired.to_i.positive?
      items << { state: "good", title: "Saved bilingual identities",
        detail: "#{paired} current EN/FR Event identities linked; Date parity is a separate check" }
    end

    freshness = assessment.dig(:dimensions, "freshness", :metrics) || {}
    selected = freshness[:selected_statements].to_i
    outdated = freshness[:extraction_age_exceeded_or_missing]
    changed = freshness[:source_changed_since_extraction].to_i
    if selected.positive? && !outdated.nil?
      items << { state: outdated.zero? && changed.zero? ? "good" : "caution",
        title: "Saved extraction age",
        detail: "#{outdated}/#{selected} selected Statements beyond the configured age threshold or missing an extraction timestamp" }
    end

    unless assessment.dig(:confidence, :independent_inventory)
      items << { state: "caution", title: "Source inventory",
        detail: "Complete source capture not independently established; verification recommended, not a detected collection failure" }
    end
    items
  end

  def health_path_for(website, webpage = nil, **options)
    webpage ? webpage_health_path(webpage, **options) : website_health_path(website, **options)
  end
end
