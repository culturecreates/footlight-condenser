# frozen_string_literal: true

module ResourceLists
  # Read-only integration boundary for validated calendar captures, local key
  # grouping, and optional event-page reciprocal-link audits.
  #
  # This is an evidence report, NOT a discovery/import contract. It never
  # mints RDF URIs, modifies Webpages, or invokes AddWebpagesJob.
  class KeyedPairingValidation
    def self.call(pages:, expected_pages:, html_by_url: {})
      new(pages: pages, expected_pages: expected_pages, html_by_url: html_by_url).call
    end

    def initialize(pages:, expected_pages:, html_by_url:)
      @pages, @expected_pages, @html_by_url = pages, expected_pages, html_by_url
    end

    def call
      raise ArgumentError, "pages must be a hash" unless @pages.is_a?(Hash)
      raise ArgumentError, "expected_pages must be a nonempty array" unless @expected_pages.is_a?(Array) && @expected_pages.any?
      raise ArgumentError, "html_by_url must be a hash" unless @html_by_url.is_a?(Hash)
      raise ArgumentError, "expected_pages must be unique EN/FR page tuples" unless
        @expected_pages.uniq == @expected_pages &&
        @expected_pages.all? { |key| key.is_a?(Array) && key.size == 2 && %w[en fr].include?(key.first.to_s) }
      raise ArgumentError, "expected_pages must cover both languages" unless @expected_pages.map { |key| key.first.to_s }.uniq.sort == %w[en fr]

      missing = @expected_pages - @pages.keys
      extra = @pages.keys - @expected_pages
      unverified = @pages.filter_map do |key, page|
        key if !page.is_a?(Hash) || page[:status] != "observed" ||
          !page[:cards].is_a?(Array) || !page[:problems].is_a?(Array) || page[:problems].any?
      end
      complete_capture = missing.empty? && extra.empty? && unverified.empty?
      streams = %w[en fr].to_h do |language|
        [language, @pages.flat_map do |(lang, _), page|
          lang.to_s == language && page.is_a?(Hash) && page[:status] == "observed" &&
            page[:cards].is_a?(Array) && page[:problems].is_a?(Array) && page[:problems].empty? ? page[:cards] : []
        end]
      end
      # An all-empty language is not evidence of a successfully empty calendar.
      # It may be a broken XPath, a fallback page, or an incomplete capture.
      empty_languages = streams.filter_map { |language, cards| language if cards.empty? }
      complete_capture &&= empty_languages.empty?
      review = KeyedCalendarReview.call(streams: streams)
      # Never promote pair candidates if any input page is missing, unverified,
      # malformed or extraneous. Page completeness and pair trust are distinct.
      audits = {}
      if complete_capture && review.errors.empty?
        review.candidates.each do |group|
          en_url = group.urls.fetch("en").first
          fr_url = group.urls.fetch("fr").first
          next unless @html_by_url.key?(en_url) || @html_by_url.key?(fr_url)

          audits[group.key] = PairedEventLinkAudit.call(
            urls: { "en" => en_url, "fr" => fr_url },
            html_by_language: {
              "en" => @html_by_url[en_url], "fr" => @html_by_url[fr_url]
            }
          )
        end
      end
      { status: !complete_capture ? "unverified_inventory" :
          review.errors.any? ? "invalid_records" :
          review.status == "all_candidates" ? "candidate_alignment" : "requires_review",
        read_only: true, inventory_authoritative: false, import_authorized: false,
        missing_pages: missing, extra_pages: extra, unverified_pages: unverified,
        empty_languages: empty_languages,
        groups: review.groups, unkeyed: review.unkeyed, errors: review.errors,
        candidate_count: complete_capture && review.errors.empty? ? review.candidates.size : 0,
        audited_pairs: audits,
        verified_pair_count: audits.values.count { |result| result.status == "verified_reciprocal_links" },
        conflict_count: audits.values.count { |result| result.status == "conflict" },
        note: "A candidate is not a verified translation. Never use this report to create or replace RDF identities." }
    end
  end
end
