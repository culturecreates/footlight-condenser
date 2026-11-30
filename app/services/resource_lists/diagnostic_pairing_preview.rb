# frozen_string_literal: true

module ResourceLists
  # Read-only pairing view of the most recent successful GroupTest snapshot.
  # Uses the exact URL/URI arrays observed during that test; never reads or
  # changes selected Statement caches, reviews, or import authorization.
  # A snapshot is diagnostic evidence, not complete discovery or an approval.
  class DiagnosticPairingPreview
    MAX_AGE = 48.hours
    Result = Struct.new(:comparison, :run_id, :completed_at, keyword_init: true)

    def self.call(website:, run:)
      return nil unless run && run.website_id == website.id && run.status == "passed" &&
        run.completed_at && run.completed_at >= Time.current - MAX_AGE

      details = run.details || {}
      return nil unless details.dig("verdicts", "extraction") == "passed"
      return nil unless details["configuration_digest"] == DiscoveryConfiguration.digest(website)
      comparison = comparison_for_pages(details["pages"])
      return nil unless comparison
      Result.new(comparison: comparison, run_id: run.id, completed_at: run.completed_at)
    end

    def self.comparison_for_pages(source_pages)
      return nil unless source_pages.is_a?(Array) && source_pages.size.between?(2, DynamicDiscoveryPlan::MAX_TOTAL_PAGES)

      pages = {}
      expected = []
      source_pages.each do |source_page|
        return nil unless source_page.is_a?(Hash) && source_page["status"] == "passed"
        language = source_page["language"]
        id = source_page["webpage_id"]
        return nil unless %w[en fr].include?(language) && id.is_a?(Integer)
        index = source_page["capture_index"]
        return nil if index && (!index.is_a?(Integer) || index < 1)
        tuple = [language, index ? "#{id}:#{index}" : id.to_s]
        return nil if pages.key?(tuple)

        results = source_page.fetch("results", {})
        urls = results.dig("Webpage URL List", "values")
        uris = results.dig("URI List", "values")
        rdf = results.dig("RDF Class", "values")
        return nil unless urls.is_a?(Array) && uris.is_a?(Array) &&
          (urls.any? || (index && source_page["terminal"] == true)) &&
          urls.size == uris.size && urls.size <= GroupTest::MAX_ITEMS && rdf == ["Event"] &&
          urls.all? { |url| url.is_a?(String) } && uris.all? { |uri| uri.is_a?(String) }

        pages[tuple] = { status: "observed", problems: [],
          cards: urls.zip(uris).map { |url, key| { url: url, key: key } } }
        expected << tuple
      end
      return nil unless expected.map(&:first).uniq.sort == %w[en fr]

      comparison = PairingComparison.call(pages: pages, expected_pages: expected, mode: :keyed)
      return nil unless comparison.status == "comparison_ready"

      comparison
    rescue ArgumentError, KeyError, TypeError
      nil
    end
  end
end
