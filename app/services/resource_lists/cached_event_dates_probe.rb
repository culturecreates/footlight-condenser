# frozen_string_literal: true

require "digest"
require "json"

module ResourceLists
  # Historical decisions consume existing, timestamped HTML evidence. This
  # class does not own a fetcher, Wringer client or write access to fetch cache.
  # Acquisition remains a separate operation.
  class CachedEventDatesProbe
    class Invalid < ArgumentError
      attr_reader :evidence
      def initialize(message, evidence: {})
        @evidence = evidence
        super(message)
      end
    end
    # Conservative preflight only. The OS boundary, not this pattern, prevents
    # indirect Ruby/FFI clients from fetching. Existing local Ruby remains valid.
    NETWORK_RUBY = /\b(?:HTTParty|Net::HTTP|Mechanize|Faraday|Typhoeus|TCPSocket|Socket|OpenURI|URI\.open|open_uri|fetch_result|FetchService|FetchCacheStore|system|exec|spawn|IO\.popen)\b|\x60/i

    def self.call(website:, candidate:, qa_pacer: nil, as_of: Time.current)
      evidence = {}
      raise Invalid, "Historical classification cannot use a live QA pacer" if qa_pacer
      raise Invalid, "Invalid saved-evidence reference time" unless (as_of.is_a?(Time) || as_of.is_a?(ActiveSupport::TimeWithZone)) && as_of <= Time.current + 1.second
      policy = EventLifecycle::Policy.for(website)

      sources = StrictPairingVerification.date_sources(website)
      exact = sources.select { |source| source.language == candidate.language }
      eligible = exact.any? ? exact : sources.select { |source| source.language.blank? }
      raise Invalid, "Exactly one selected #{candidate.language.upcase} Dates DSL is required" unless eligible.one?
      source = eligible.first

      dates_dsl = EventLifecycle::SavedDocumentEvaluator.expand(source.algorithm_value)
      marker = policy.configuration.fetch("mode") == "publisher_marker" ? policy.marker(candidate.language) : policy.markers[candidate.language]
      marker_dsl = marker && EventLifecycle::SavedDocumentEvaluator.expand(marker.fetch("dsl"))
      raise Invalid, "Network-capable Ruby is not a saved-document transformation" if
        [dates_dsl, marker_dsl].compact.flat_map { |expanded| expanded.fetch(:steps) }
          .any? { |step| step.start_with?("ruby=") && step.match?(NETWORK_RUBY) }

      url = candidate.fetch_url
      key = Distillator::WringerUrlKey.call(url).uri_key
      # QA copies first consume their private cache. Reading the shared cache
      # is allowed, but never writing it or using it for an HTTP refresh.
      qa = website.test_copy_of_website_id.present?
      private_key = Distillator::QaFetchIsolation.cache_key(uri_key: key, website_id: website.id) if qa
      cache = Distillator::FetchCache.find_by(uri_key: private_key) if qa
      namespace = cache ? "qa_private" : (qa ? "inherited_read_only" : "shared_read_only")
      cache ||= Distillator::FetchCache.find_by(uri_key: key)
      raise Invalid, "Cached Event HTML unavailable" unless cache

      successful_attempt = cache.http_response_code.to_i.between?(200, 299)
      content_field = successful_attempt ? (cache.body.present? ? "body" : "html") : (cache.html.present? ? "html" : "body")
      html = content_field == "body" ? cache.body : cache.html
      evidence = { source_id: source.id, checked_at: Time.current.iso8601(6), reference_time: as_of.iso8601(6),
        source_dsl: { algorithm: source.algorithm_value, steps: dates_dsl.fetch(:steps), library: dates_dsl.fetch(:evidence), digest: dates_dsl.fetch(:digest) },
        policy: { seedurl: policy.seedurl, profile: policy.profile, digest: policy.digest, inherited: policy.inherited,
          configuration: policy.configuration, markers: policy.markers },
        fetch: { identity: Digest::SHA256.hexdigest(url), cache_id: cache.id, namespace: namespace,
          source_url: url, final_url: cache.final_url.presence || url,
          content_field: content_field, latest_body_fingerprint: (Digest::SHA256.hexdigest(cache.body) if cache.body.is_a?(String)),
          fingerprint: (Digest::SHA256.hexdigest(html) if html.is_a?(String)),
          source_fetched_at: cache.successful_refresh&.iso8601(6), latest_attempt_at: cache.scrape_date&.iso8601(6),
          http_status: cache.http_response_code, usage: "cached", result: "unverified" } }
      raise Invalid, "Cached Event HTML has no successful publisher observation" unless cache.successful_refresh && html.present?
      # Retained successful HTML is distinct from the latest failed attempt.
      # Keep its fingerprint/provenance, but never manufacture an HTTP 200.
      raise Invalid, "Latest cache attempt is not a successful response" unless cache.http_response_code.to_i.between?(200, 299)
      raise Invalid, "Cached Event evidence is newer than the reference time" if cache.successful_refresh > as_of + 1.second ||
        (cache.scrape_date && cache.scrape_date > as_of + 1.second)
      raise Invalid, "Cached Event evidence is stale" if cache.successful_refresh < as_of - policy.configuration.fetch("max_evidence_age_days").days
      raise Invalid, "Cached Event document is untrusted" if Distillator::PageEvidence.call(body: html).flagged?
      raise Invalid, "Cached Event URL redirected" if cache.final_url.present? && cache.final_url != url

      page = Webpage.new(website: website, language: candidate.language, url: url,
        rdf_uri: candidate.proposed_rdf_uri, rdfs_class: source.property.rdfs_class)
      extracted = EventLifecycle::SavedDocumentEvaluator.call(html: html, url: url,
        dates: dates_dsl, marker: marker_dsl, property: source.property, webpage: page)
      dates = extracted.fetch("dates")
      decision = EventLifecycle::Classifier.call(policy: policy, language: candidate.language,
        status: dates.empty? ? "undated" : "dated", dates: dates, marker_values: extracted.fetch("marker_values"), today: as_of.in_time_zone.to_date)
      evidence[:fetch][:result] = "ok"
      evidence[:lifecycle] = decision.to_h.merge(dates: dates, status: dates.empty? ? "undated" : "dated",
        raw_dates: extracted.fetch("raw_dates"), marker_values: extracted.fetch("marker_values"),
        marker_dsl_digest: marker_dsl&.fetch(:digest), isolation: EventLifecycle::NoFetchSandbox::VERSION,
        implementation_digest: EventLifecycle::Evidence.implementation_digest)
      evidence[:past_event] = { kind: "site_past_event_marker", marker: marker.fetch("label", "publisher_past_marker") } if decision.marker_positive
      if html.match?(/<html\b/i)
        evidence[:language_links] = PairedEventLinkAudit.document(url: url, html: html, language: candidate.language)
      end
      EventDatesProbe::Result.new(status: dates.empty? ? "undated" : "dated", dates: dates, evidence: evidence)
    rescue Invalid, Dsl::LibraryExpander::Error, EventLifecycle::Policy::Invalid,
        EventLifecycle::SavedDocumentEvaluator::Invalid, EventLifecycle::NoFetchSandbox::Unavailable => error
      raise Invalid.new(error.message, evidence: evidence)
    end
  end
end
