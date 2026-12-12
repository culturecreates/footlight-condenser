module EventReviewsHelper
  def event_review_inspect(statement, body)
    link_to body, evidence_website_event_reviews_path(@website || statement.webpage.website, **(@filters || {}), statement_id: statement.id),
      data: { review_evidence: statement.id }, class: 'event-review-inspect-value', title: 'Inspect saved evidence for this value'
  end

  def event_review_field_groups(targets, label)
    label == 'Title' ? targets.group_by(&:cache).values : targets.map { |row| [row] }
  end

  def event_review_parsed_value(value)
    JSON.parse(value.to_s)
  rescue JSON::ParserError
    value
  end

  def event_review_date(value)
    if value.match?(/\A\d{4}-\d{2}-\d{2}\z/)
      Date.iso8601(value)
      content_tag(:time, "#{value} · time/timezone not supplied", datetime: value)
    elsif value.match?(/(?:Z|[+-]\d{2}:?\d{2})\z/)
      date = Time.iso8601(value)
      content_tag(:time, date.strftime('%Y-%m-%d %H:%M:%S %:z'), datetime: value)
    else
      "#{value} · time/timezone not verified"
    end
  rescue ArgumentError
    "#{value} · unrecognized saved Date"
  end

  def event_review_entity_values(value)
    entries = value.is_a?(Array) && value.first.is_a?(String) ? [value] : value
    entries if entries.is_a?(Array) && entries.all? { |entry| entry.is_a?(Array) && entry.size >= 2 && entry.first(2).all? { |item| item.is_a?(String) } && entry.drop(2).all? { |pair| pair.is_a?(Array) && pair.size == 2 && pair.all? { |item| item.is_a?(String) } } }
  end

  def event_review_inline_image(value)
    value if value.to_s.bytesize < 256_000 && value.to_s.match?(%r{\Adata:image/(?:png|jpeg|gif|webp);base64,[A-Za-z0-9+/=\s]+\z}i)
  end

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

  def event_review_primary_text(value, label)
    return value unless ['Event status', 'Attendance mode'].include?(label)
    # Only exact canonical saved enums are renamed. Unknown/multiple names
    # and publisher text are never guessed into a status.
    key = value.sub(%r{\Ahttps?://schema\.org/}, '')
    { 'EventScheduled' => 'Scheduled', 'EventCancelled' => 'Cancelled', 'EventPostponed' => 'Postponed',
      'EventRescheduled' => 'Rescheduled', 'EventMovedOnline' => 'Moved online', 'OfflineEventAttendanceMode' => 'In person',
      'OnlineEventAttendanceMode' => 'Online', 'MixedEventAttendanceMode' => 'In person and online' }.fetch(key, value)
  end

  def event_review_compact_url(value)
    uri = URI.parse(value.to_s)
    uri.is_a?(URI::HTTP) && uri.host.present? && uri.userinfo.nil? ? "#{uri.host}#{uri.path == '/' ? '' : uri.path}" : 'Saved offer identifier'
  rescue URI::InvalidURIError
    'Unrecognized saved URL'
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
