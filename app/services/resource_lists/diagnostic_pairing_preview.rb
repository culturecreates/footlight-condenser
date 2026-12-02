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
      comparison = for_collection(website: website, pages: details["pages"], snapshot: details["snapshot"])
      return nil unless comparison
      Result.new(comparison: comparison, run_id: run.id, completed_at: run.completed_at)
    end

    def self.for_collection(website:, pages:, snapshot: nil)
      if snapshot&.fetch("status", nil) == "complete_capture"
        audit = StoredPairingAudit.from_snapshot(website: website, snapshot: snapshot)
        PairingComparison.for_audit(website: website, audit: audit)
      else
        natural = comparison_for_pages(pages, mode: :natural)
        keyed = comparison_for_pages(pages, mode: :keyed)
        sources = %w[en fr].map do |language|
          { language: language, keyed: true,
            pairing_keys_supplied: Array(pages).select { |page| page["language"] == language }.any? do |page|
              page.dig("results", "Pairing Key List") || PairingComparison.supplied_keys?(Source.find_by(id: page.dig("results", "URI List", "source_id")))
            end, cards: Array(keyed&.rows).flat_map { |row| row.fetch(language.to_sym) }.map { |item| item.slice(:url, :key) } }
        end
        audit = StoredPairingAudit::Result.new(natural: natural, keyed: keyed, sources: sources)
        PairingComparison.for_audit(website: website, audit: audit)
      end
    end

    def self.comparison_for_pages(source_pages, mode: :keyed)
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

        pairing_keys = results.dig("Pairing Key List", "values")
        return nil if pairing_keys && (!pairing_keys.is_a?(Array) || pairing_keys.size != urls.size)
        keys = mode == :keyed && pairing_keys ? pairing_keys : uris
        pages[tuple] = { status: "observed", problems: [],
          cards: urls.zip(keys).map { |url, key| { url: url, key: key } } }
        expected << tuple
      end
      return nil unless expected.map(&:first).uniq.sort == %w[en fr]

      comparison = PairingComparison.call(pages: pages, expected_pages: expected, mode: mode)
      return nil unless comparison.status == "comparison_ready"

      comparison
    rescue ArgumentError, KeyError, TypeError
      nil
    end
  end
end
