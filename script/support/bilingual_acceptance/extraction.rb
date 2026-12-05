# frozen_string_literal: true
module BilingualAcceptance
  MissingEvidence = Class.new(Exception)
  class Extraction
    PROPERTIES = %w[Dates Price Location].freeze
    def initialize(cache:)
      @cache = cache
      @helper = StatementsHelper.build_refresh_proxy(cookies: {})
    end
    def loader(url:)
      item = @cache.lookup(url)
      raise MissingEvidence, item.fetch("classification") unless item["status"] == "PASS"
      # A nested 404 does not establish the historical response's original
      # status. Keep it inconclusive instead of inventing a successful HTTP 200.
      raise MissingEvidence, "nested_retained_body_requires_response_provenance" unless item["latest_http_status"].between?(200, 299)
      row = @cache.row_for(url)
      { "url" => url, "response" => response(row, url).deep_stringify_keys }
    end
    def for_event(website:, identity:, documents:)
      property_ids = Statements::RefreshWebpageStatementsService.property_ids_for_class_name("Event", [])
      sources = website.sources.includes(:property).where(selected: true, property_id: property_ids).to_a
      documents.to_h do |language, coverage|
        candidates = coverage.fetch("documents", []).select { |item| item["status"] == "PASS" && item["declared_language"] == language }.uniq { |item| item["url"] }
        if !candidates.one?
          next [language, PROPERTIES.to_h { |property| [property, inconclusive("independent_language_document_missing_or_ambiguous")] }]
        end
        document = candidates.first
        row = @cache.row_for(document.fetch("url"))
        page = Webpage.new(website: website, url: document.fetch("url"), language: language,
          rdf_uri: identity.sub(Graph::PREFIX, "footlight:"), rdfs_class: RdfsClass.find_by!(name: "Event"))
        properties = PROPERTIES.to_h do |property|
          eligible = sources.select { |source| source.property.label == property && source.language == language }
          eligible = sources.select { |source| source.property.label == property && source.language.blank? } if eligible.empty?
          value = eligible.one? ? execute(page: page, source: eligible.first, row: row) : inconclusive("selected_source_missing_or_ambiguous")
          [property, value]
        end
        [language, properties]
      end
    end
    def probe(page:, source:)
      item = @cache.lookup(page.url)
      return inconclusive(item.fetch("classification")) unless item["status"] == "PASS"
      execute(page: page, source: source, row: @cache.row_for(page.url))
    end
    private
    def execute(page:, source:, row:)
      fetch = Statements::PageFetch.new(render_js: source.render_js?, scrape_options: {})
      fetch.call { response(row, page.url).deep_symbolize_keys }
      result = nil
      ActiveRecord::Base.transaction(requires_new: true) do
        raw = ResourceLists::DiagnosticExtraction.call(webpage: page, source: source, page_fetch: fetch,
          helper: @helper, scrape_options: { force_scrape: true }, fetch_mode: :replay, allow_manual: false)
        raise MissingEvidence, "extraction_aborted" if raw.nil? || (raw.is_a?(Array) && raw.first == "abort_update")
        value = if source.property.label == "Location"
          # Do not turn a venue name into the expected published URI or call
          # reconciliation APIs. Only explicit extracted URIs can establish it.
          raw
        else
          @helper.format_datatype(raw, source.property, page)
        end
        fingerprint = if source.property.label == "Location"
          uris = Array(raw).select { |entry| entry.is_a?(String) && entry.match?(/\A(?:https?:\/\/|footlight:|adr:)/) }
          uris.size == Array(raw).size && uris.any? ? uris.sort : nil
        else
          ResourceLists::BilingualPropertyAudit.normalize_value(source.property.label, JSON.generate(value))
        end
        result = { "status" => "PASS", "source_id" => source.id, "source_language" => source.language,
          "source_sha256" => Digest::SHA256.hexdigest(source.algorithm_value.to_s), "origin" => "independent_historical_page",
          "source_url" => page.url, "html_sha256" => Digest::SHA256.hexdigest(row.fetch("html")),
          "latest_http_status" => row["http_response_code"].to_i,
          "cache_origin" => row.fetch("cache_origin", "wringer_csv"),
          "successful_refresh" => row["successful_refresh"], "scrape_date" => row["scrape_date"],
          "value" => value, "fingerprint" => fingerprint,
          "fingerprint_status" => fingerprint.nil? ? "INCONCLUSIVE" : "PASS" }
        if source.property.label == "Dates" && raw == []
          result["dates_status"] = "successfully_extracted_empty_not_past_proof"
          result["fingerprint_status"] = "INCONCLUSIVE"
        end
        if source.property.label == "Dates" && raw != [] && fingerprint.nil?
          result.merge!("status" => "FAIL", "reason" => "nonempty_dates_cannot_be_normalized")
        end
        raise ActiveRecord::Rollback
      end
      result
    rescue MissingEvidence => error
      inconclusive(error.message).merge("source_id" => source.id)
    rescue NetworkGuard::Blocked
      inconclusive("unrecorded_network_or_process_blocked").merge("source_id" => source.id)
    rescue ResourceLists::DiagnosticExtraction::Invalid
      inconclusive("unsupported_independent_source").merge("source_id" => source.id)
    rescue StandardError => error
      { "status" => "FAIL", "reason" => "extraction_or_formatting_error", "error_class" => error.class.name, "source_id" => source.id }
    end
    def response(row, url)
      { "status" => "ok", "body" => row.fetch("html"), "headers" => {}, "final_url" => url, "redirect_chain" => [],
        "wringer" => { "http_code" => row["http_response_code"].to_i, "cache_hit" => true,
          "signals" => { "historical_acceptance" => true, "latest_recorded_http_status" => row["http_response_code"].to_i } } }
    end
    def inconclusive(reason) = { "status" => "INCONCLUSIVE", "reason" => reason }
  end
end
