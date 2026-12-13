module HealthHelper
  def health_content_review_path(website, webpage, path)
    uri = URI.parse(path.to_s)
    return if uri.host || uri.scheme || uri.path != health_path_for(website, webpage)
    query = Rack::Utils.parse_nested_query(uri.query)
    filters = query.slice(*(Health::AffectedPopulation::FILTER_KEYS - [:population_page]).map(&:to_s)).symbolize_keys
    return unless Health::AffectedPopulation.valid_filters?(filters, webpage: webpage)
    return if Health::AffectedPopulation::URL_KINDS.include?(filters[:population]) || filters[:population_type] == 'resource_list'
    website_event_reviews_path(website, **filters, health_webpage_id: webpage&.id)
  rescue URI::InvalidURIError, ArgumentError
    nil
  end

  def health_sort_header(label, type: "text", descending: nil, initial: false)
    descending = type.in?(%w[number date]) if descending.nil?
    direction = descending ? "desc" : "asc"
    tag.th(scope: "col", aria: { sort: initial ? (descending ? "descending" : "ascending") : "none" }) do
      tag.button(label, type: "button", class: "health-sort-header",
        data: { health_sort_type: type, health_sort_default: direction })
    end
  end

  def health_state_label(state)
    { "stop" => "Stop", "danger" => "Danger", "caution" => "Caution", "unverified" => "Unverified",
      "observed" => "Observed", "not_applicable" => "Not applicable" }.fetch(state.to_s, "Unverified")
  end


  # Hover/focus definitions belong to the numbers themselves so operators can
  # distinguish saved webpage, Event identity, and ResourceList capture cohorts.
  def health_metric_hint(value, explanation)
    tag.span(value, class: "website-metric-hint", title: explanation, tabindex: "0",
      aria: { label: "#{value}. #{explanation}" })
  end

  def health_status_explanation(state)
    {
      "observed" => "Enough applicable saved evidence exists for this dimension; this is not independent publisher certification.",
      "unverified" => "Required independent or time-relevant evidence is missing. Unknown is not a recorded failure.",
      "caution" => "Saved evidence shows a condition needing review; other dimensions may still be healthy.",
      "danger" => "Recorded evidence indicates a serious problem that warrants investigation.",
      "stop" => "An integrity problem prevents a safe positive assessment.",
      "not_applicable" => "This dimension or measure does not apply to the selected scope."
    }.fetch(state.to_s, "Status applies only to this evidence dimension, not to the entire Website.")
  end

  def health_metric_explanation(dimension, population_version: 2)
    case dimension.to_s
    when "coverage"
      "Numerator: distinct eligible configured source URLs with saved Event webpages. Denominator: eligible URLs in the verified complete ResourceList capture, excluding independently confirmed past URLs. Not a census of all live publisher Events."
    when "correctness"
      "Numerator: current identity-resolved Event RDF identities with usable saved Title, Dates and Location or VirtualLocation. Denominator: assessed current resolved Event identities. Confirmed historical, temporally unresolved-only and pending identities are excluded; an expired archive date alone does not exclude a current Event."
    when "freshness"
      if population_version == 2
        "Numerator: selected non-manual Statements from Website-owned Sources whose extraction age is missing or exceeds the threshold. Denominator: that same inspected population, regardless of Source default selection. Protected manual values are excluded. Historical records may contribute; this is not a count of Events."
      else
        "Historical definition: all individually selected Statements in the inspected scope, including manual values. Not comparable to the newer non-manual population."
      end
    when "consistency"
      "Counts relate to saved Event RDF identities and their language representations, not independent proof of matching publisher Dates."
    else
      "This measure uses saved evidence only; inspect the dimension's cohort and confidence details."
    end
  end

  def health_hint_first_fraction(message, explanation)
    match = message.to_s.match(/\d+\/\d+/)
    return message unless match

    safe_join([message[0...match.begin(0)], health_metric_hint(match[0], explanation),
      message[match.end(0)..]])
  end

  def health_dimension_finding(name, dimension)
    health_hint_first_fraction(dimension[:finding], health_metric_explanation(name,
      population_version: dimension.dig(:metrics, :statement_population_version) || 1))
  end

  def health_operational_issue_text(issue)
    message = issue[:summary].to_s
    case issue[:code]
    when "individual_event_requirements"
      health_hint_first_fraction(message, "Numerator: current resolved Event identities missing at least one usable required publication field. Denominator: all assessed current resolved Event identities. Confirmed historical and pending identities are excluded; an expired archive date alone does not exclude a current Event. Different missing fields can overlap.")
    when "selected_extraction_problems"
      match = message.match(/\A\d+/)
      return message unless match

      safe_join([health_metric_hint(match[0], "Selected, non-manual Statement records with problem status in the saved assessment scope. Counts Statements, not distinct Events or webpages."),
        message[match.end(0)..]])
    else
      message
    end
  end

  # Older saved reports may not contain the additive summary field.
  def health_traffic_state(assessment)
    assessment.dig(:summary, :state) || Health::AssessmentSummary.call(assessment).fetch(:state)
  end

  # Three independent risks: having the expected source records does not prove
  # their values are valid, and valid saved values do not prove they are fresh.
  def health_traffic_items(assessment)
    states = assessment[:traffic_signals] || Health::TrafficSignals.call(assessment)
    coverage = assessment.dig(:dimensions, "coverage") || {}
    coverage_metrics = coverage[:metrics] || {}
    expected = coverage_metrics[:expected_source_urls]
    existence = if assessment.dig(:confidence, :independent_inventory) && !expected.nil?
      { state: states.fetch(:existence),
        title: "Existence / acquisition",
        detail: "#{coverage_metrics[:acquired_source_urls]}/#{expected} expected source URLs acquired in the verified configured capture",
        metric: "#{coverage_metrics[:acquired_source_urls]}/#{expected}", metric_explanation: health_metric_explanation("coverage") }
    else
      { state: states.fetch(:existence), title: "Existence / acquisition",
        detail: "Expected source inventory not independently verified; missing Events have not been established" }
    end

    correctness = assessment.dig(:dimensions, "correctness") || {}
    validity_metrics = correctness[:metrics] || {}
    total = validity_metrics[:assessed_current_resolved_events].to_i
    valid = validity_metrics[:publishable_requirements_met].to_i
    validity = if total.positive?
      { state: states.fetch(:validity),
        title: "Validity / required data",
        detail: "#{valid}/#{total} current Events satisfy saved publication requirements; live semantic correctness not checked",
        metric: "#{valid}/#{total}", metric_explanation: health_metric_explanation("correctness") }
    else
      { state: states.fetch(:validity), title: "Validity / required data", detail: "No current resolved Events available for a saved-data assessment" }
    end

    freshness_metrics = assessment.dig(:dimensions, "freshness", :metrics) || {}
    selected = freshness_metrics[:selected_statements].to_i
    outdated = freshness_metrics[:extraction_age_exceeded_or_missing]
    changed = freshness_metrics[:source_changed_since_extraction].to_i
    population_version = freshness_metrics[:statement_population_version] || 1
    population_label = population_version == 2 ? "selected non-manual Statements" : "selected Statements"
    freshness = if selected.positive? && !outdated.nil?
      changed_note = changed.positive? ? "; #{changed} #{population_label} predate their Source update" : ""
      { state: states.fetch(:freshness),
        title: "Freshness / extraction",
        detail: "#{outdated}/#{selected} #{population_label} outside the configured age threshold#{changed_note}; source inventory currency is separate",
        metric: "#{outdated}/#{selected}", metric_explanation: health_metric_explanation("freshness", population_version: population_version) }
    elsif changed.positive?
      { state: states.fetch(:freshness), title: "Freshness / extraction", detail: "#{changed} #{population_label} predate Source updates; no applicable extraction-age target" }
    else
      { state: states.fetch(:freshness), title: "Freshness / extraction",
        detail: "No applicable extraction-age measurement; source inventory currency is a separate check" }
    end

    if population_version == 2 && freshness_metrics[:manual_selected_statements].to_i.positive?
      freshness[:detail] += "; #{freshness_metrics[:manual_selected_statements]} protected manual Statements excluded"
      if freshness_metrics[:manual_predates_source_update].to_i.positive?
        freshness[:detail] += " (#{freshness_metrics[:manual_predates_source_update]} predate Source updates; no automatic refresh required)"
      end
    end
    if population_version == 2 && freshness_metrics[:other_excluded_selected_statements].to_i.positive?
      freshness[:detail] += "; #{freshness_metrics[:other_excluded_selected_statements]} other selected Statements outside the acquisition scope"
    end
    missing_list = Array(assessment[:operational_issues]).find { |issue| issue[:code].in?(%w[missing_resource_list_language no_resource_list]) }
    if missing_list
      existence[:detail] = missing_list[:summary]
      existence.delete(:metric)
      existence.delete(:metric_explanation)
    end
    [[existence, "discovery.configured_urls_acquired"], [validity, "events.saved_requirements"], [freshness, "extraction.outside_age_target"]].each do |item, key|
      measurement = assessment.dig(:measurements, key)
      item[:detail] += "; partial evidence scope" if measurement&.fetch(:state) == "partial"
      item[:detail] += "; capture is stale" if measurement&.fetch(:currency) == "stale"
    end
    [existence, validity, freshness]
  end

  # Display observation age without turning malformed historical evidence
  # into a view exception or incorrectly describing it as recent.
  def health_observation_age_days(timestamp)
    return if timestamp.blank?
    observed = timestamp.is_a?(Time) ? timestamp : Time.iso8601(timestamp.to_s)
    [(Time.current - observed) / 86_400.0, 0].max.round(1)
  rescue ArgumentError, TypeError
    nil
  end

  def health_path_for(website, webpage = nil, **options)
    webpage ? webpage_health_path(webpage, **options) : website_health_path(website, **options)
  end
end
