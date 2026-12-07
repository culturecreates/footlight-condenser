# frozen_string_literal: true

require "digest"
require "json"

module ResourceLists
  # Historical decisions consume existing, timestamped HTML evidence. This
  # class does not own a fetcher, Wringer client or write access to fetch cache.
  # Acquisition remains a separate operation.
  class CachedEventDatesProbe
    Invalid = Class.new(ArgumentError)
    # Existing Dates DSL may transform extracted values with trusted Ruby. Do
    # not admit URL/API instructions in a cached-document evaluation.
    LOCAL_STEPS = %w[xpath xpath_sanitize if_xpath unless_xpath css time_zone ruby].freeze
    NETWORK_RUBY = /\b(?:HTTParty|Net::HTTP|Mechanize|Faraday|Typhoeus|TCPSocket|Socket|OpenURI|URI\.open|open_uri|fetch_result|FetchService|FetchCacheStore|system|exec|spawn|IO\.popen)\b|\x60/i

    def self.call(website:, candidate:, qa_pacer: nil)
      raise Invalid, "Historical classification cannot use a live QA pacer" if qa_pacer

      sources = StrictPairingVerification.date_sources(website)
      exact = sources.select { |source| source.language == candidate.language }
      eligible = exact.any? ? exact : sources.select { |source| source.language.blank? }
      raise Invalid, "Exactly one selected #{candidate.language.upcase} Dates DSL is required" unless eligible.one?
      source = eligible.first

      steps = Dsl::LibraryExpander.call(source.algorithm_value.to_s).fetch(:steps)
      raise Invalid, "Cached Dates DSL requires local extraction steps" if steps.empty? ||
        steps.any? { |step| !LOCAL_STEPS.include?(step.partition("=").first) ||
          (step.start_with?("ruby=") && step.match?(NETWORK_RUBY)) }

      url = candidate.fetch_url
      key = Distillator::WringerUrlKey.call(url).uri_key
      # QA copies first consume their private cache. Reading the shared cache
      # is allowed, but never writing it or using it for an HTTP refresh.
      keys = []
      keys << Distillator::QaFetchIsolation.cache_key(uri_key: key, website_id: website.id) if website.test_copy_of_website_id.present?
      keys << key
      cache = keys.lazy.map { |cache_key| Distillator::FetchCache.find_by(uri_key: cache_key) }
        .find { |row| row && row.successful_refresh.present? && (row.body.present? || row.html.present?) }
      raise Invalid, "Cached Event HTML unavailable" unless cache

      html = cache.body.presence || cache.html
      raise Invalid, "Cached Event document is untrusted" if Distillator::PageEvidence.call(body: html).flagged?
      raise Invalid, "Cached Event URL redirected" if cache.final_url.present? && cache.final_url != url

      page = Webpage.new(website: website, language: candidate.language, url: url,
        rdf_uri: candidate.proposed_rdf_uri, rdfs_class: source.property.rdfs_class)
      runner = Dsl::Core::AlgorithmRunner.new(url: url, render_js: false,
        tracer: Dsl::Tracing::NullTracer.new, scrape_options: {})
      raw = runner.run(steps.join(";"), snapshot_html: html)
      raise Invalid, "Dates extraction aborted or returned no result" if raw.nil? ||
        (raw.is_a?(Array) && raw.first == "abort_update")
      helper = StatementsHelper.build_refresh_proxy(cookies: {})
      dates = if raw == []
        []
      else
        parsed = SavedEventDates.parse(JSON.generate(helper.format_datatype(raw, source.property, page)))
        raise Invalid, "Invalid cached Event Dates" unless parsed && parsed[:date_count] <= StrictPairingVerification::MAX_DATES
        parsed.fetch(:date_values)
      end
      response = { status: :ok, http_code: 200, body: html }
      evidence = { source_id: source.id, checked_at: Time.current.iso8601(6),
        fetch: { identity: Digest::SHA256.hexdigest(url), cache_id: cache.id,
          fingerprint: Digest::SHA256.hexdigest(html), source_fetched_at: cache.successful_refresh.iso8601(6),
          http_status: 200, result: "ok", usage: "cached" } }
      evidence.merge!(EventDatesProbe.document_evidence(website: website, url: url,
        language: candidate.language, response: response, response_url: url))
      EventDatesProbe::Result.new(status: dates.empty? ? "undated" : "dated", dates: dates, evidence: evidence)
    rescue Dsl::LibraryExpander::Error => error
      raise Invalid, error.message
    end
  end
end
