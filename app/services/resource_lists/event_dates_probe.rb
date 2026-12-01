# frozen_string_literal: true

module ResourceLists
  # Distinguish a successfully extracted empty array from aborted/invalid Dates
  # and failed fetches. Empty dates never follow from an exception or nil.
  class EventDatesProbe
    Result = Data.define(:status, :dates, :evidence)

    def self.call(website:, candidate:, qa_pacer: nil)
      language = candidate.language
      sources = StrictPairingVerification.date_sources(website)
      exact = sources.select { |source| source.language == language }
      eligible = exact.any? ? exact : sources.select { |source| source.language.blank? }
      raise ArgumentError, "Exactly one selected #{language.upcase} Dates DSL is required" unless eligible.one?
      source = eligible.first
      page = Webpage.new(website: website, language: language, url: candidate.fetch_url,
        rdf_uri: candidate.proposed_rdf_uri, rdfs_class: source.property.rdfs_class)
      fetch = DiagnosticExtraction.page_fetch(page, source: source)
      helper = StatementsHelper.build_refresh_proxy(cookies: {})
      qa_pacer&.before_fetch!(candidate.fetch_url)
      raw = DiagnosticExtraction.call(webpage: page, source: source, page_fetch: fetch,
        allow_manual: false, helper: helper, scrape_options: { force_scrape: true }, fetch_mode: nil)
      response = fetch.result
      qa_pacer&.observe!(response: response)
      unless response && response[:status].to_s == "ok" && response[:http_code].to_i.between?(200, 299) &&
          response[:body].is_a?(String) && response[:body].present?
        raise ArgumentError, "Successful Event page fetch not confirmed"
      end
      evidence = { source_id: source.id, checked_at: Time.current.iso8601(6),
        fetch: Statements::FetchProvenance.document(candidate.fetch_url, response) }
      evidence[:language_links] = PairedEventLinkAudit.document(url: candidate.fetch_url, html: response.fetch(:body), language: language)
      if website.seedurl == "placedesarts-com" || website.test_copy_of_website&.seedurl == "placedesarts-com"
        document = Nokogiri::HTML(response.fetch(:body))
        status_tag = language == "en" ? "past_event" : "evenement_passe"
        marker = document.at_xpath("//*[contains(concat(' ', normalize-space(@class), ' '), ' info__wrapper ')]/*[@data-tag='#{status_tag}']")
        evidence[:past_event] = { kind: "site_past_event_marker", marker: "data-tag=#{status_tag}" } if marker
      end
      return Result.new(status: "undated", dates: [], evidence: evidence) if raw == []
      raise ArgumentError, "Dates extraction aborted or returned no result" if raw.nil? ||
        (raw.is_a?(Array) && raw.first == "abort_update")
      parsed = SavedEventDates.parse(JSON.generate(helper.format_datatype(raw, source.property, page)))
      raise ArgumentError, "Invalid Event Dates" unless parsed && parsed[:date_count] <= StrictPairingVerification::MAX_DATES
      Result.new(status: "dated", dates: parsed.fetch(:date_values), evidence: evidence)
    end
  end
end
