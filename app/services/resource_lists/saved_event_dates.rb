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
        properties: { label: "Dates" })
        .pluck(:id, :webpage_id, :source_id, :cache, :cache_refreshed)
      candidates = rows.group_by { |_, webpage_id, _source_id, _cache, _refreshed| webpage_id }
        .transform_values do |values|
          parsed = values.filter_map do |statement_id, webpage_id, source_id, cache, refreshed|
            date = parse(cache)
            next unless date

            date.merge(date_statement_id: statement_id, date_webpage_id: webpage_id,
              date_source_id: source_id, date_refreshed_at: refreshed)
          end
          parsed.one? ? parsed.first : nil
        end
      # The Statement owner is definitive even when the DSL fetches another
      # document internally; do not label the owner as a verified fetch URL.
      webpages.each_with_object({}) do |(id, url), result|
        result[url] = candidates.fetch(id).merge(date_statement_page_url: url) if candidates[id]
      end
    end

    def self.validate_iso!(value)
      if value.include?("T")
        DateTime.iso8601(value)
        # DateTime can normalize out-of-range offsets; do not accept them as
        # independently verified clock evidence.
        if (offset = value.match(/([+-])(\d{2}):(\d{2})\z/))
          raise Date::Error, "Invalid UTC offset" if offset[2].to_i > 23 || offset[3].to_i > 59
        end
      else
        Date.iso8601(value)
      end
    end
    private_class_method :validate_iso!

    def self.parse(cache)
      return nil unless cache.is_a?(String) && cache.bytesize.between?(1, MAX_CACHE_BYTES)
      value = JSON.parse(cache)
      values = value.is_a?(String) ? [value] : value
      return nil unless values.is_a?(Array) && values.any? && values.all? { |v| v.is_a?(String) && v.match?(ISO_DATE) }
      values.each { |v| validate_iso!(v) }
      dates = values.sort
      { date_sort: dates.first[0, 16], date_display: dates.first, date_count: dates.size, date_values: dates }
    rescue JSON::ParserError
      begin
        return nil unless cache.match?(ISO_DATE)
        validate_iso!(cache)
        { date_sort: cache[0, 16], date_display: cache, date_count: 1, date_values: [cache] }
      rescue Date::Error
        nil
      end
    rescue Date::Error
      nil
    end
  end
end
