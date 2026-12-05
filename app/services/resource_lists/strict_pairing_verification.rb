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

    def self.date_sources(website)
      Source.joins(:property).where(website_id: website.id, selected: true,
        properties: { label: "Dates", rdfs_class_id: RdfsClass.find_by(name: "Event")&.id })
        .where(language: ["en", "fr", ""]).includes(:property).order(:id).to_a
    end

    def self.current_digest(website, audit: StoredPairingAudit.call(website: website))
      snapshot_digest(website: website, audit: audit, sources: date_sources(website))
    end

    def self.current?(run:, website:, audit:)
      timestamps = audit.sources.flat_map { |entry| [entry[:refreshed_at], entry[:uri_refreshed_at]] }
      run.created_at >= Time.current - MAX_LIST_AGE && timestamps.any? && timestamps.none?(&:nil?) &&
        timestamps.min >= Time.current - MAX_LIST_AGE && timestamps.max - timestamps.min <= MAX_LIST_SKEW &&
        audit.sources.all? { |entry| entry[:valid] && entry[:keyed] } &&
        run.snapshot_digest == current_digest(website, audit: audit)
    end

    def self.snapshot_digest(website:, audit:, sources:)
      lists = audit.sources.map do |entry|
        [entry[:id], entry[:language], entry[:valid], entry[:keyed], entry[:errors], entry[:refreshed_at]&.iso8601(6),
          entry[:uri_refreshed_at]&.iso8601(6),
          entry[:cards].map { |card| [card[:url], card[:key]] }]
      end
      configs = sources.map do |source|
        [source.id, source.language, source.updated_at&.iso8601(6),
          source.property_id, source.algorithm_value, source.render_js, source.json_post?]
      end
      # Reuse the authoritative extraction configuration/library fingerprint.
      # Approval and stored identity drift must not leave old evidence current.
      pairing = PairingComparison.for_audit(website: website, audit: audit)&.rows&.map do |row|
        [row[:key], row[:status], row[:review_decision_id], row[:review_issues], %i[en fr].map { |lang| row.fetch(lang).map { |item| [item[:url], item.dig(:metadata, :rdf_uri)] } }]
      end
      inputs = ["strict_pairing_v3", website.id, website.resource_list_pairing_mode,
        Distillator::TransitionFingerprint.configuration(website), lists, configs, pairing]
      inputs << audit.snapshot_digest if audit.respond_to?(:snapshot_digest)
      Digest::SHA256.hexdigest(JSON.generate(inputs))
    end

    def initialize(website:, audit:, extractor:)
      @website = website
      @audit = audit
      @extractor = extractor
    end

    def call
      audit = @audit || StoredPairingAudit.call(website: @website)
      sources = self.class.date_sources(@website)
      digest = self.class.snapshot_digest(website: @website, audit: audit, sources: sources)
      lists = audit.sources
      comparison = PairingComparison.for_audit(website: @website, audit: audit)
      return result("inconclusive", digest, "Both selected EN/FR ResourceLists are required") unless
        comparison && comparison.status == "comparison_ready" && lists.map { |item| item[:language] }.uniq.sort == %w[en fr] && lists.any? && lists.all? { |item| item[:valid] && item[:keyed] }
      timestamps = lists.flat_map { |item| [item[:refreshed_at], item[:uri_refreshed_at]] }
      return result("inconclusive", digest, "EN/FR URL and URI Lists are not refreshed together") if
        timestamps.any?(&:nil?) || timestamps.max - timestamps.min > MAX_LIST_SKEW
      return result("inconclusive", digest, "ResourceList evidence is stale") if
        timestamps.min < Time.current - MAX_LIST_AGE
      rows = comparison.rows
      return result("blocked", digest, "No bounded one-to-one candidate inventory") if
        rows.empty? || rows.size > MAX_PAIRS || rows.any? { |r| r[:status] != "candidate_pair" ||
          !r[:en].one? || !r[:fr].one? }
      configured = {}
      %w[en fr].each do |language|
        specific = sources.select { |s| s.language == language }
        candidates = specific.any? ? specific : sources.select { |s| s.language.blank? }
        return result("inconclusive", digest, "Exactly one selected #{language.upcase} Dates DSL is required") unless candidates.one?
        src = candidates.first
        begin
          DiagnosticExtraction.validate!(src, allow_manual: false)
        rescue DiagnosticExtraction::Invalid => error
          return result("inconclusive", digest, error.message)
        end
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
        verdict, pairing_basis, data_consistency = assess_dates(evidence["en"][:dates], evidence["fr"][:dates])
        diagnostics << { key: row[:key], status: verdict, pairing_basis: pairing_basis,
          data_consistency: data_consistency, en: evidence["en"], fr: evidence["fr"] }
      end
      # A calendar-only agreement cannot establish a unique pairing if
      # another candidate has the same performance-day multiset. Key equality
      # alone is not independent translation evidence.
      diagnostics.each do |row|
        next unless row[:status] == "calendar_agree"
        days = calendar_days(row.dig(:en, :dates))
        competing_en = diagnostics.count { |other| calendar_days(other.dig(:en, :dates)) == days }
        competing_fr = diagnostics.count { |other| calendar_days(other.dig(:fr, :dates)) == days }
        next if competing_en == 1 && competing_fr == 1

        row[:status] = "inconclusive"
        row[:pairing_basis] = "ambiguous_calendar_dates"
      end
      # One remaining EN/FR candidate can be identified by exclusion within
      # a bounded, unique keyed snapshot. This is a *diagnostic inference*:
      # saved ResourceLists do not prove complete website traversal. Keep the
      # import gate closed until independent completeness is established.
      # Missing extractions are not promoted to an inferred match.
      unresolved = diagnostics.select { |row| row[:status] == "disagree" }
      confirmed = diagnostics.count { |row| %w[agree calendar_agree].include?(row[:status]) }
      if diagnostics.size > 1 && unresolved.one? && confirmed == diagnostics.size - 1
        unresolved.first[:status] = "residual_unique"
        unresolved.first[:pairing_basis] = "sole_remaining_keyed_candidate"
      end
      status = if diagnostics.any? { |row| %w[disagree residual_unique].include?(row[:status]) }
        "blocked"
      elsif diagnostics.any? { |row| row[:status] == "inconclusive" }
        "inconclusive"
      else
        "verified"
      end
      Result.new(status: status, digest: digest, rows: diagnostics,
        reason: (status == "verified" ? nil : "Pairing requires further evidence: conflicting, missing, or residual-only Dates"),
        list_ids: lists.map { |item| item[:id] }.uniq)
    end

    private

    def result(status, digest, reason)
      Result.new(status: status, digest: digest, rows: [], reason: reason, list_ids: [])
    end

    # Pairing evidence and data quality are separate decisions. Matching
    # calendar-day multisets with equal performance counts corroborates an
    # already unique URI-key candidate; it does not justify overwriting times.
    # Keep local date labels as published, without cross-zone conversion.
    def assess_dates(en_dates, fr_dates)
      return ["inconclusive", nil, "unavailable"] if en_dates.blank? || fr_dates.blank?
      return ["agree", "exact_datetimes", "exact"] if en_dates == fr_dates

      en_days = calendar_days(en_dates)
      fr_days = calendar_days(fr_dates)
      if en_days == fr_days
        ["calendar_agree", "calendar_dates", "time_disagreement"]
      else
        ["disagree", nil, "calendar_disagreement"]
      end
    end

    def calendar_days(values)
      return nil if values.blank?
      values.map { |date| date.to_s[0, 10] }.sort
    end

    def extract(url:, source:)
      return @extractor.call(url, source) if @extractor

      # The existing DSL/fetch pipeline owns all cache and refresh decisions.
      helper = StatementsHelper.build_refresh_proxy(cookies: {})
      webpage = Webpage.new(url: url, website: @website, language: source.language,
        rdfs_class: source.property.rdfs_class, rdf_uri: "urn:pairing:verification")
      raw = DiagnosticExtraction.call(webpage: webpage, source: source, allow_manual: false, helper: helper)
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
