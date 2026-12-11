# frozen_string_literal: true

module ResourceLists
  # Distinguish a successfully extracted empty array from aborted/invalid Dates
  # and failed fetches. Empty dates never follow from an exception or nil.
  class EventDatesProbe
    Result = Data.define(:status, :dates, :evidence)
    Blocked = Class.new(StandardError) # A publisher refusal stops further probes; it is not missing Dates.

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
      fetch.observe_statement!
      fetch.before_fetch = qa_pacer&.method(:before_fetch!)
      fetch.after_fetch = ->(result) { qa_pacer&.observe!(response: result) }
      raw = DiagnosticExtraction.call(webpage: page, source: source, page_fetch: fetch,
        allow_manual: false, helper: helper, scrape_options: { force_scrape: true }, fetch_mode: nil)
      raise QaFetchPacer::Stopped, "QA fetch stopped: #{qa_pacer.halt_reason}" if qa_pacer&.halt_reason
      response = fetch.result || fetch.last_response
      # Do not continue a large source inventory after an explicit publisher
      # refusal. Treat rate limits/access denial as a run-level stop, never
      # as a blank Dates result or an ordinary per-URL hold.
      code = response && response[:http_code].to_i
      headers = response && response[:headers].to_h
      retry_after = headers&.any? { |name, value| name.to_s.downcase == "retry-after" && value.present? }
      raise Blocked, "Publisher refused independent Dates probing (HTTP #{code})" if
        [403, 429].include?(code) || (code == 503 && retry_after)
      response_url = fetch.result ? candidate.fetch_url : fetch.last_url
      unless response && response[:status].to_s == "ok" && response[:http_code].to_i.between?(200, 299) &&
          response[:body].is_a?(String) && response[:body].present?
        raise ArgumentError, "Successful Event page fetch not confirmed"
      end
      raise ArgumentError, "Untrusted Event document" if Distillator::PageEvidence.call(body: response[:body]).flagged?
      evidence = { source_id: source.id, checked_at: Time.current.iso8601(6),
        fetch: Statements::FetchProvenance.document(response_url, response) }
      evidence.merge!(document_evidence(website: website, url: candidate.fetch_url, language: language, response: response, response_url: response_url))
      return Result.new(status: "undated", dates: [], evidence: evidence) if raw == []
      raise ArgumentError, "Dates extraction aborted or returned no result" if raw.nil? ||
        (raw.is_a?(Array) && raw.first == "abort_update")
      parsed = SavedEventDates.parse(JSON.generate(helper.format_datatype(raw, source.property, page)))
      raise ArgumentError, "Invalid Event Dates" unless parsed && parsed[:date_count] <= StrictPairingVerification::MAX_DATES
      Result.new(status: "dated", dates: parsed.fetch(:date_values), evidence: evidence)
    end
    def self.document_evidence(website:, url:, language:, response:, response_url:)
      return {} unless response && response[:status].to_s == "ok" && response[:http_code].to_i.between?(200, 299) &&
        response[:body].is_a?(String) && !Distillator::PageEvidence.call(body: response[:body]).flagged?
      evidence = {}
      own_html = response_url == url && response[:body].match?(/<html\b/i)
      evidence[:language_links] = PairedEventLinkAudit.document(url: url, html: response.fetch(:body), language: language) if own_html
      if response_url == url
        policy = EventLifecycle::Policy.for(website)
        marker = policy.markers[language]
        if marker
          observation = EventLifecycle::SavedDocumentEvaluator.observe(html: response.fetch(:body), url: url, algorithm: marker.fetch("dsl"))
          evidence[:publisher_observation] = observation.merge(policy_digest: policy.digest)
          if observation.fetch(:values).any? { |value| marker.fetch("equals").include?(value) }
            evidence[:past_event] = { kind: "site_past_event_marker", marker: marker.fetch("label", "publisher_past_marker") }
          end
        end
      end
      evidence
    rescue EventLifecycle::Policy::NotConfigured
      evidence
    end

  end
end
