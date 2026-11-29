# frozen_string_literal: true

require "digest"
require "nokogiri"
require "uri"

module ResourceLists
  # A fail-closed, read-only audit of operator-saved Cogeco calendar HTML.
  # Not part of production discovery; no fetch, persistence or RDF minting.
  class CogecoSnapshotValidation
    ROOT = "https://www.amphitheatrecogeco.com"
    PATHS = { "fr" => "/spectacles", "en" => "/en/shows" }.freeze
    ITEM_XPATH = "//li[contains(concat(' ',normalize-space(@class),' '),' listingShows_wrapper ')]"
    URL_XPATH = ".//h3[contains(@class,'listingShows_title')]/a/@href"
    KEY_XPATH = ".//div[contains(@class,'listingShows_imgWrapper')]//img/@src"
    MAX_BYTES = 5 * 1024 * 1024

    def self.call(language:, page:, html:)
      lang = language.to_s
      raise ArgumentError, "unknown language" unless PATHS.key?(lang)
      raise ArgumentError, "page must be 1..4" unless (1..4).cover?(page)
      raise ArgumentError, "empty or oversized snapshot" unless html.is_a?(String) && html.bytesize.between?(1, MAX_BYTES)

      doc = Nokogiri::HTML(html)
      evidence = Distillator::PageEvidence.call(body: html)
      problems = []
      problems << "page_content_#{evidence.status}" if evidence.flagged?
      document_language = doc.at_css("html")&.[]("lang").to_s.downcase.split("-").first
      problems << "document_language_mismatch" if document_language.present? && document_language != lang

      # Do not infer page identity from its filename or the originally requested URL.
      active_nodes = doc.css('a[aria-current="page"], li.active a, li.current a, .pagination .active, .pagination .current, .pagination [aria-current="page"]')
      active_pages = active_nodes.filter_map do |node|
        text = node.text.to_s.strip
        Integer(text, 10) if text.match?(/\A[1-4]\z/)
      end.uniq
      problems << "active_page_unverified" unless active_pages == [page]

      base = ROOT + PATHS.fetch(lang)
      extraction = ResourceLists::KeyedCalendarExtractor.call(
        html: html, base_url: base, item_xpath: ITEM_XPATH,
        url_xpath: URL_XPATH, key_xpath: KEY_XPATH)
      problems.concat(extraction.errors)
      # Images are candidate keys, not proof of identity: they may be shared
      # across distinct shows or changed by a CDN.
      { status: problems.empty? ? "observed" : "unverified",
        language: lang, page: page, observed_active_pages: active_pages,
        cards: extraction.records, problems: problems,
        sha256: Digest::SHA256.hexdigest(html), page_evidence: evidence.to_signals }
    end
  end
end
