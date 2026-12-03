# frozen_string_literal: true

require "uri"
require "time"

module ResourceLists
  # The ordered XPath output is evidence for each visited calendar page, not
  # evidence that the final URL and URI arrays have the same native order.
  class ObservedUrlOrder
    VERSION = 2
    MAX_URLS = 2_000
    MAX_URL_BYTES = 2_048
    MAX_PAGES = 100

    def self.capture(raw:, webpage:)
      return nil if raw.is_a?(Hash) && raw[:overflow]
      items = raw.is_a?(Hash) ? raw[:observations] : nil
      return nil unless items.is_a?(Array) && items.any? && items.size <= MAX_PAGES
      observations = items.filter_map { |item| normalize(item) }
      return nil unless observations.size == items.size
      # Every visited page can contribute one URL-producing XPath. Multiple
      # candidate XPath outputs for the same page are ambiguous, not merged.
      return nil unless observations.map { |item| item["page_url"] }.uniq.size == observations.size
      { "version" => VERSION, "observations" => observations }
    end

    def self.normalize(item)
      return nil unless item.is_a?(Hash)
      base_url = item[:source_url] || item["source_url"] || item["page_url"]
      xpath = item[:xpath] || item["xpath"]
      hrefs = item[:hrefs] || item["hrefs"]
      return nil unless base_url.is_a?(String) && xpath.is_a?(String) &&
        xpath.strip.match?(%r{/@href\s*\z}) &&
        hrefs.is_a?(Array) && hrefs.size.between?(1, MAX_URLS)
      base = URI.parse(base_url)
      return nil unless %w[http https].include?(base.scheme) && base.host && base.userinfo.nil?

      urls = hrefs.map do |href|
        return nil unless href.is_a?(String) && href.bytesize.between?(1, MAX_URL_BYTES)
        url = URI.join(base_url, href.strip)
        return nil unless %w[http https].include?(url.scheme) && url.host == base.host &&
          url.port == base.port && url.userinfo.nil? && url.fragment.nil?
        url.to_s
      end
      { "page_url" => base_url, "xpath" => xpath, "urls" => urls }
    rescue URI::InvalidURIError, ArgumentError
      nil
    end

    def self.from_statement(statement)
      saved = statement.fetch_provenance
      return nil unless saved.is_a?(Hash)
      raw = saved["raw_url_order"]
      return nil unless raw.is_a?(Hash) && raw["version"] == VERSION
      return nil unless statement.cache_refreshed && saved.dig("saved", "recorded_at").present?
      return nil unless (Time.iso8601(saved.dig("saved", "recorded_at")) - statement.cache_refreshed).abs <= 1.second
      observations = raw["observations"]
      return nil unless observations.is_a?(Array) && observations.size.between?(1, MAX_PAGES) && observations.all? { |item| item.is_a?(Hash) }
      rebuilt = capture(raw: { observations: observations.map { |item|
        { source_url: item["page_url"], xpath: item["xpath"], hrefs: item["urls"] } } },
        webpage: statement.webpage)
      return nil unless rebuilt && rebuilt["observations"] == observations
      raw
    rescue ArgumentError, TypeError
      nil
    end

    def self.urls_for(statement, page_url:)
      from_statement(statement)&.fetch("observations")&.find { |item| item["page_url"] == page_url }&.fetch("urls")
    end
  end
end
