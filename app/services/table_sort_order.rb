# frozen_string_literal: true

# First selection shows the greatest measured value or newest receipt.
# Names/identifiers that are textual remain alphabetical; ordinal urgency
# ranks (P0 highest) have an explicit ascending direction. Never infer
# semantics from a translated heading or from the displayed cell text.
module TableSortOrder
  DESCENDING_COLUMNS = %w[
    id website_id property_id rdfs_class_id webpage_id
    created_at updated_at archive_date date schedule_time last_refresh
    cache_refreshed cache_changed scrape_date successful_refresh
    first_seen_at last_seen_at observed_at recorded_at completed_at
    http_response_code html_bytes body_bytes
    webpages_count event_pages_count publishable_event_percentage statements_count
    refreshed_24h updated_24h schedule_every_days occurrences
    selected selected_individual manual render_js auto_review
  ].freeze

  def self.first_direction(column)
    DESCENDING_COLUMNS.include?(column.to_s) ? "desc" : "asc"
  end

  def self.next_direction(column, current_sort:, current_direction:)
    return first_direction(column) unless column.to_s == current_sort.to_s && %w[asc desc].include?(current_direction.to_s)

    current_direction.to_s == "asc" ? "desc" : "asc"
  end
end
