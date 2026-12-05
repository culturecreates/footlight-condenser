# frozen_string_literal: true

require "digest"
require "nokogiri"
require "uri"

module ResourceLists
  # Non-mutating audit of operator-saved Cogeco calendar HTML.
  # No scraping DSL, RDF URI generation or database access. All page identity
  # and coverage gates must pass before this labels an alignment conclusive.
  class CogecoMultiPagePairingAudit
    ROOT = "https://www.amphitheatrecogeco.com"
    PATHS = { "en" => "/en/shows", "fr" => "/spectacles" }.freeze
    EXPECTED_PAGES = (0..3).to_a.freeze
    MAX_BYTES = 5 * 1024 * 1024
    ITEMS = "//li[contains(concat(' ',normalize-space(@class),' '),' listingShows_wrapper ')]"
    URL_XPATH = ".//h3[contains(@class,'listingShows_title')]/a/@href"
    KEY_XPATH = ".//div[contains(@class,'listingShows_imgWrapper')]//img/@src"

    def self.call(captures:)
      raise ArgumentError, "captures must be a hash" unless captures.is_a?(Hash)
      rows = []
      errors = []
      streams = PATHS.keys.to_h { |lang| [lang, []] }
      fingerprints = {}
      captures.each do |language, pages|
        lang = language.to_s
        raise ArgumentError, "Unsupported language #{lang}" unless PATHS.key?(lang)
        raise ArgumentError, "pages must be a hash" unless pages.is_a?(Hash)
        pages.each do |index, html|
          number = Integer(index)
          raise ArgumentError, "Out-of-scope page #{number}" unless EXPECTED_PAGES.include?(number)
          row = inspect_page(lang, number, html)
          rows << row
          errors.concat(row[:errors].map { |error| "#{lang}[#{number}]: #{error}" })
          next unless row[:status] == "observed"
          if fingerprints.key?([lang, row[:sha256]]) && fingerprints[[lang, row[:sha256]]] != number
            errors << "#{lang}[#{number}]: duplicate_html_different_page"
          end
          fingerprints[[lang, row[:sha256]]] = number
          streams[lang].concat(row[:records])
        end
      end
      required = PATHS.keys.product(EXPECTED_PAGES)
      missing = required - rows.map { |row| [row[:language], row[:page]] }
      valid = missing.empty? && errors.empty? && rows.size == required.size
      alignment = ResourceLists::KeyedCalendarAlignment.call(streams: streams)
      { capture_status: valid ? "verified_pages" : "unverified_pages", captured: rows.sort_by { |row| [row[:language], row[:page]] },
        missing_pages: missing, errors: errors,
        pairing_status: valid ? alignment.status : "not_evaluated_incomplete_evidence",
        matched_pairs: valid ? alignment.pairs.count { |pair| pair.urls.values.none?(&:nil?) } : nil,
        unmatched: valid ? alignment.unmatched.map { |pair| { key: pair.key, urls: pair.urls } } : [],
        alignment_errors: valid ? alignment.errors : [],
        pairing_digest: valid && alignment.errors.empty? ? alignment.digest : nil,
        import_authorized: false, rdf_minted: 0,
        note: "Source image paths are candidate keys, not independently proven persistent event IDs. No Webpage import, cached list mutation, archival or RDF minting." }
    end

    def self.inspect_page(language, page, html)
      raise ArgumentError, "Empty or oversized HTML" unless html.is_a?(String) && html.bytesize.between?(1, MAX_BYTES)
      doc = Nokogiri::HTML(html)
      checks = Distillator::PageEvidence.call(body: html)
      url = page_url(language, page)
      extracted = ResourceLists::KeyedCalendarExtractor.call(html: html, base_url: url,
        item_xpath: ITEMS, url_xpath: URL_XPATH, key_xpath: KEY_XPATH)
      title = doc.at_css("head title")&.text.to_s.downcase
      marker = active_page_number(doc, url)
      errors = []
      errors << "page_evidence: #{checks.status} (#{checks.reasons.join(',')})" if checks.flagged?
      errors << "wrong_calendar_title" unless title.include?(language == "en" ? "shows" : "spectacles")
      errors << "page_identity_unverified" if marker.nil?
      errors << "page_identity_mismatch: observed=#{marker}" if marker && marker != page
      errors.concat(extracted.errors)
      { language: language, page: page, requested_url: url, active_page: marker,
        status: errors.empty? ? "observed" : "unverified", sha256: Digest::SHA256.hexdigest(html),
        card_count: extracted.records.size, records: extracted.records, errors: errors }
    end
    private_class_method :inspect_page

    def self.page_url(language, page)
      "#{ROOT}#{PATHS.fetch(language)}?p=#{page}"
    end
    private_class_method :page_url

    def self.active_page_number(doc, base)
      selected = doc.css('a[aria-current="page"], a.active[href*="p="], .pagination .active a, .pagination a.active, .pagination .current a, [class*="pagination"] [aria-current="page"]')
      pages = selected.filter_map do |element|
        link = element.name == "a" ? element : element.at_css("a[href]")
        next unless link
        uri = URI.join(base, link["href"].to_s)
        next unless uri.host == URI.parse(ROOT).host && uri.path == URI.parse(base).path &&
          uri.userinfo.nil? && uri.fragment.nil?
        params = URI.decode_www_form(uri.query.to_s)
        next unless params.all? { |key, _| key == "p" } && params.length <= 1
        value = params.empty? ? "0" : params.first[1]
        value.to_i if value.match?(/\A(?:0|[1-9]\d*)\z/) && EXPECTED_PAGES.include?(value.to_i)
      rescue URI::InvalidURIError, ArgumentError
        nil
      end.uniq
      pages.first if pages.one?
    end
    private_class_method :active_page_number
  end
end
