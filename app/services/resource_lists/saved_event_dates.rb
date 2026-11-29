# frozen_string_literal: true

require "json"
require "date"

module ResourceLists
  # Optional read-only display evidence: existing selected Event Dates only.
  # A calendar-local date/time is preserved as published; we do not guess zones.
  class SavedEventDates
    MAX_CACHE_BYTES = 32_768
    ISO_DATE = /\A\d{4}-\d{2}-\d{2}(?:T\d{2}:\d{2}(?::\d{2})?(?:Z|[+-]\d{2}:\d{2})?)?\z/

    def self.for_webpages(website:, webpages:)
      return {} if webpages.empty?

      ids = webpages.map(&:first)
      rows = Statement.joins(source: :property).where(webpage_id: ids,
        selected_individual: true, status: %w[ok updated],
        sources: { selected: true, website_id: website.id },
        properties: { label: "Dates" }).pluck(:webpage_id, :cache)
      candidates = rows.group_by(&:first).transform_values do |values|
        parsed = values.filter_map { |_, cache| parse(cache) }
        parsed.one? ? parsed.first : nil
      end
      webpages.each_with_object({}) do |(id, url), result|
        result[url] = candidates.fetch(id) if candidates[id]
      end
    end

    def self.parse(cache)
      return nil unless cache.is_a?(String) && cache.bytesize.between?(1, MAX_CACHE_BYTES)
      value = JSON.parse(cache)
      values = value.is_a?(String) ? [value] : value
      return nil unless values.is_a?(Array) && values.any? && values.all? { |v| v.is_a?(String) && v.match?(ISO_DATE) }
      values.each { |v| Date.iso8601(v) }
      dates = values.uniq.sort
      { date_sort: dates.first[0, 16], date_display: dates.first, date_count: dates.size, date_values: dates }
    rescue JSON::ParserError
      begin
        return nil unless cache.match?(ISO_DATE)
        Date.iso8601(cache)
        { date_sort: cache[0, 16], date_display: cache, date_count: 1, date_values: [cache] }
      rescue Date::Error
        nil
      end
    rescue Date::Error
      nil
    end
  end
end
