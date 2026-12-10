# frozen_string_literal: true

module SourceTests
  # Local diagnostic acquisition only: no Statement refresh, cache-store write,
  # or legacy cache-or-fetch fallback. Fresh native GET retains normal URL
  # safety and pacing; rendered acquisition requires a separate contract.
  class DocumentProvider
    Unavailable = Class.new(StandardError)
    MAX_BYTES = 2_000_000
    Observation = Data.define(:document, :mode)

    def self.call(webpage:, source:, mode: "cached", render_js: false)
      case mode
      when "cached"
        document = Distillator::CachedDocumentResolver.call(website: webpage.website,
          url: webpage.url, wringer: nil, local_only: true)
      when "fresh"
        raise Unavailable, "Fresh acquisition is disabled in fetch replay mode" if ENV["REPLAY_FETCH"].present?
        raise Unavailable, "Fresh rendered acquisition is not supported by this diagnostic pilot" if render_js
        result = Distillator::Pacing::Context.with_website(webpage.website) do
          Distillator::FetchService.guarded_internal_fetch(url: webpage.url, render_js: false,
            scrape_options: { json_post: false })
        end
        code = result[:http_code].to_i
        unless result[:status] == :ok && code.between?(200, 299) && result[:body].is_a?(String)
          raise Unavailable, "Fresh acquisition failed (#{code.positive? ? "HTTP #{code}" : "fetch unavailable"}); no cached fallback used"
        end
        now = Time.current
        document = Distillator::CachedDocumentResolver::Document.new(id: nil, body: result[:body], html: nil,
          successful_refresh: now, scrape_date: now, http_response_code: code,
          final_url: result[:final_url], uri_key: nil,
          provenance: { provider: "native_diagnostic", namespace: "diagnostic_fresh", original_url: webpage.url })
      else
        raise Unavailable, "Unknown diagnostic document mode"
      end
      validate!(document)
      Observation.new(document: document, mode: mode)
    rescue Distillator::Pacing::Deferred => error
      raise Unavailable, "Fresh acquisition deferred by pacing (#{error.reason}#{"; retry after #{error.retry_at.iso8601}" if error.retry_at})"
    rescue Distillator::CachedDocumentResolver::Unavailable => error
      raise Unavailable, error.message
    end

    def self.validate!(document)
      unless document && document.http_response_code.to_i.between?(200, 299) && document.successful_refresh &&
          document.content.is_a?(String) && document.content.present? && document.content.bytesize <= MAX_BYTES
        raise Unavailable, "No eligible successful diagnostic document (missing, unsuccessful or exceeds the size limit)"
      end
    end
  end
end
