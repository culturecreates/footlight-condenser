# frozen_string_literal: true

require "digest"
require "json"

module ResourceLists
  # A site-wide, fail-closed evaluation of independently extracted EN/FR Dates
  # for *candidate* pairs. Works before Event Webpages are imported and never
  # trusts a pre-existing RDF identity as evidence of correspondence.
  class StrictPairingVerification
    Result = Struct.new(:status, :digest, :rows, :reason, :list_ids, keyword_init: true)
    MAX_PAIRS = 500
    MAX_DATES = 100
    MAX_LIST_SKEW = 10.minutes
    MAX_LIST_AGE = 48.hours

    def self.call(website:, audit: nil, extractor: nil)
      new(website: website, audit: audit, extractor: extractor).call
    end

    def self.snapshot_digest(website:, audit:, sources:)
      lists = audit.sources.map do |entry|
        [entry[:id], entry[:language], entry[:refreshed_at]&.iso8601(6),
          entry[:uri_refreshed_at]&.iso8601(6),
          entry[:cards].map { |card| [card[:url], card[:key]] }]
      end
      configs = sources.map do |source|
        [source.id, source.language, source.updated_at&.iso8601(6),
          source.property_id, source.algorithm_value, source.render_js, source.json_post?]
      end
      Digest::SHA256.hexdigest(JSON.generate([website.id, lists, configs]))
    end

    def initialize(website:, audit:, extractor:)
      @website = website
      @audit = audit
      @extractor = extractor
    end

    def call
      audit = @audit || StoredPairingAudit.call(website: @website)
      sources = Source.joins(:property).where(website_id: @website.id, selected: true,
        properties: { label: "Dates", rdfs_class_id: RdfsClass.find_by(name: "Event")&.id })
        .where(language: ["en", "fr", ""]).includes(:property).order(:id).to_a
      digest = self.class.snapshot_digest(website: @website, audit: audit, sources: sources)
      lists = audit.sources
      return result("inconclusive", digest, "Both selected EN/FR ResourceLists are required") unless
        audit.keyed && audit.keyed.status == "comparison_ready" && lists.any? && lists.all? { |item| item[:valid] && item[:keyed] }
      timestamps = lists.flat_map { |item| [item[:refreshed_at], item[:uri_refreshed_at]] }
      return result("inconclusive", digest, "EN/FR URL and URI Lists are not refreshed together") if
        timestamps.any?(&:nil?) || timestamps.max - timestamps.min > MAX_LIST_SKEW
      return result("inconclusive", digest, "ResourceList evidence is stale") if
        timestamps.min < Time.current - MAX_LIST_AGE
      rows = audit.keyed.rows
      return result("blocked", digest, "No bounded one-to-one candidate inventory") if
        rows.empty? || rows.size > MAX_PAIRS || rows.any? { |r| r[:status] != "candidate_pair" ||
          !r[:en].one? || !r[:fr].one? }
      configured = {}
      %w[en fr].each do |language|
        specific = sources.select { |s| s.language == language }
        candidates = specific.any? ? specific : sources.select { |s| s.language.blank? }
        return result("inconclusive", digest, "Exactly one selected #{language.upcase} Dates DSL is required") unless candidates.one?
        src = candidates.first
        return result("inconclusive", digest, "Manual/POST Dates source cannot be automatically verified") if
          src.json_post? || src.algorithm_value.blank? || src.algorithm_value.split(";").any? { |step| step.strip.start_with?("manual=") }
        configured[language] = src
      end

      diagnostics = []
      # Each candidate is extracted from its own URL; never reuse dates from
      # the other language or from the candidate's previously stored identity.
      rows.each do |row|
        evidence = {}
        %w[en fr].each do |language|
          card = row.fetch(language.to_sym).first
          source = configured.fetch(language)
          dates = extract(url: card.fetch(:url), source: source)
          evidence[language] = { url: card.fetch(:url), source_id: source.id,
            dates: dates && dates[:date_values], date_count: dates && dates[:date_count] }
        end
        verdict = if evidence.values.any? { |value| value[:dates].blank? }
          "inconclusive"
        elsif evidence["en"][:dates] == evidence["fr"][:dates]
          "agree"
        else
          "disagree"
        end
        diagnostics << { key: row[:key], status: verdict, en: evidence["en"], fr: evidence["fr"] }
      end
      status = if diagnostics.any? { |row| row[:status] == "disagree" }
        "blocked"
      elsif diagnostics.any? { |row| row[:status] == "inconclusive" }
        "inconclusive"
      else
        "verified"
      end
      Result.new(status: status, digest: digest, rows: diagnostics,
        reason: (status == "verified" ? nil : "Independent bilingual Dates did not all agree"),
        list_ids: lists.map { |item| item[:id] })
    end

    private

    def result(status, digest, reason)
      Result.new(status: status, digest: digest, rows: [], reason: reason, list_ids: [])
    end

    def extract(url:, source:)
      return @extractor.call(url, source) if @extractor

      # The existing DSL/fetch pipeline owns all cache and refresh decisions.
      helper = StatementsHelper.build_refresh_proxy(cookies: {})
      webpage = Webpage.new(url: url, website: @website, language: source.language,
        rdfs_class: source.property.rdfs_class, rdf_uri: "urn:pairing:verification")
      raw = helper.run_dsl(algorithm: source.algorithm_value, render_js: source.render_js,
        language: source.language, url: url,
        scrape_options: { website: @website, website_id: @website.id, mode: :internal,
          json_post: source.json_post? })
      return nil if raw.is_a?(Array) && raw.first == "abort_update"
      converted = helper.format_datatype(raw, source.property, webpage)
      parsed = SavedEventDates.parse(JSON.generate(converted))
      parsed if parsed && parsed[:date_values].size <= MAX_DATES
    rescue StandardError => error
      Rails.logger.warn(event: "resource_list.strict_pairing_date_failed",
        website_id: @website.id, source_id: source.id, error_class: error.class.name)
      nil
    end
  end
end
