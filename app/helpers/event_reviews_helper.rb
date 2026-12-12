module EventReviewsHelper
  def event_review_health_path
    options = @filters.slice(*(Health::AffectedPopulation::FILTER_KEYS - [:population_page]).map(&:to_s)).symbolize_keys
    if @filters['health_webpage_id'].present?
      webpage_health_path(@filters['health_webpage_id'], **options)
    else
      website_health_path(@website, **options)
    end
  end

  def event_review_value(value)
    return 'No saved value' if value.blank?
    parsed = JSON.parse(value)
    case parsed
    when Array then parsed.map { |item| item.is_a?(Array) ? item.flatten.join(' · ') : item.to_s }.join("\n")
    when Hash then JSON.pretty_generate(parsed)
    else parsed.to_s
    end
  rescue JSON::ParserError, TypeError
    value.to_s
  end

  def event_review_safe_url(value)
    uri = URI.parse(value.to_s)
    value if uri.is_a?(URI::HTTP) && uri.host.present? && uri.userinfo.nil?
  rescue URI::InvalidURIError
    nil
  end

  def event_review_sort(column, label)
    harmonized_sortable_header(column, label, filters: @filters, current_sort: @filters.fetch('sort', 'attention'),
      current_direction: @filters.fetch('direction', 'asc'))
  end
end
