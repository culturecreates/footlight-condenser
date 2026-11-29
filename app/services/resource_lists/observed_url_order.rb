# frozen_string_literal: true

require "uri"
require "json"

module ResourceLists
  # Immutable evidence from a single URL List refresh, not an identity claim.
  # This is intentionally narrower than a full website-order capture: XPath
  # must be an unambiguous href extraction on the ResourceList's own page.
  class ObservedUrlOrder
    VERSION = 1
    MAX_URLS = 2_000
    MAX_URL_BYTES = 2_048

    def self.capture(raw:, webpage:)
      return nil unless raw.is_a?(Hash) && raw[:candidate_count] == 1
      return nil unless raw[:source_url] == webpage.url
      return nil unless raw[:xpath].to_s.match?(%r{/@href\s*\z})
      hrefs = raw[:hrefs]
      return nil unless hrefs.is_a?(Array) && hrefs.size.between?(1, MAX_URLS)

      base = URI.parse(webpage.url)
      return nil unless %w[http https].include?(base.scheme) && base.host && !base.userinfo

      urls = hrefs.map do |href|
        return nil unless href.is_a?(String) && href.bytesize.between?(1, MAX_URL_BYTES)
        url = URI.join(webpage.url, href.strip)
        return nil unless %w[http https].include?(url.scheme) && url.host == base.host &&
          url.port == base.port && url.userinfo.nil? && url.fragment.nil?
        url.to_s
      end
      { "version" => VERSION, "page_url" => webpage.url, "xpath" => raw[:xpath],
        "urls" => urls }
    rescue URI::InvalidURIError, ArgumentError
      nil
    end

    def self.from_statement(statement)
      saved = statement.fetch_provenance
      return nil unless saved.is_a?(Hash)
      raw = saved["raw_url_order"]
      return nil unless raw.is_a?(Hash) && raw["version"] == VERSION
      return nil unless raw["page_url"] == statement.webpage.url
      return nil unless raw["xpath"].is_a?(String) && raw["xpath"].match?(%r{/@href\s*\z})
      urls = raw["urls"]
      return nil unless urls.is_a?(Array) && urls.size.between?(1, MAX_URLS)
      return nil unless urls.all? { |url| url.is_a?(String) && url.bytesize.between?(1, MAX_URL_BYTES) }
      return nil unless statement.cache_refreshed && saved.dig("saved", "recorded_at").present?
      return nil unless (Time.iso8601(saved.dig("saved", "recorded_at")) - statement.cache_refreshed).abs <= 1.second

      canonical = capture(raw: { candidate_count: 1, source_url: raw["page_url"],
        xpath: raw["xpath"], hrefs: urls }, webpage: statement.webpage)
      return nil unless canonical && canonical["urls"] == urls
      raw
    rescue ArgumentError, TypeError
      nil
    end
  end
end
