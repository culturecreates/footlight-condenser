# frozen_string_literal: true

require "json"

module ResourceLists
  # Compare independently extracted Event values (not bilingual stored
  # Statements). An operator captures one active ResourceList language at a
  # time, with a complete independent Dates receipt. Price and Location
  # evidence must be supplied separately from that language's Event URLs.
  #
  # This is a read-only acceptance check, never pairing authorization.
  class IndependentLanguageFingerprintParity
    MAX_AGE = LanguageRefreshParity::MAX_AGE
    MAX_SKEW = LanguageRefreshParity::MAX_SKEW
    Result = Data.define(:status, :counts, :properties, :composite, :errors) do
      def passed? = status == "passed"
    end

    # Evidence format: { "FR event URL" => {
    #   "Price" => { "status" => "extracted", "cache" => "[]" },
    #   "Location" => { "status" => "extracted", "cache" => "..." } } }
    # A successfully extracted empty Price [] is a known absence; nil/missing
    # evidence is not. Only the corresponding language's independently
    # extracted Event page may supply each value.
    def self.call(fr_run:, en_run:, fr_properties:, en_properties:, now: Time.current)
      date_verdict = LanguageRefreshParity.call(fr_run: fr_run, en_run: en_run, now: now)
      errors = date_verdict.errors.dup
      per_language = {
        "fr" => [fr_run, fr_properties],
        "en" => [en_run, en_properties]
      }
      fingerprints = {}
      coverage = {}
      per_language.each do |language, (run, extra)|
        events = candidate_events(run, language, extra, errors)
        fingerprints[language] = []
        coverage[language] = %w[Dates Price Location].to_h { |property| [property, 0] }
        events.each do |candidate|
          url = candidate.fetch("discovered_url")
          evidence = run.details.fetch("date_evidence", {})[url]
          dates = evidence.is_a?(Hash) && evidence["status"] == "dated" ? evidence["dates"] : nil
          dates = SavedEventDates.parse(JSON.generate(dates))&.fetch(:date_values) if dates
          coverage[language]["Dates"] += 1 if dates
          parts = %w[Price Location].map do |property|
            info = extra[url][property] if extra.is_a?(Hash) && extra[url].is_a?(Hash)
            if info.is_a?(Hash) && info["status"] == "extracted" && info["language"] == language &&
                info["source_url"] == url && info["cache"].is_a?(String)
              normalized = BilingualPropertyAudit.normalize_value(property, info["cache"])
              coverage[language][property] += 1 unless normalized.nil?
              normalized
            end
          end
          if dates && parts.none?(&:nil?)
            fingerprints[language] << JSON.generate([dates, *parts])
          else
            errors << "#{language.upcase}: incomplete independent Dates/Price/Location extraction"
          end
        end
      end
      counts = date_verdict.counts
      left = fingerprints.fetch("fr").tally
      right = fingerprints.fetch("en").tally
      unmatched_fr = left.sum { |key, count| [count - right.fetch(key, 0), 0].max }
      unmatched_en = right.sum { |key, count| [count - left.fetch(key, 0), 0].max }
      if errors.empty? && (unmatched_fr.positive? || unmatched_en.positive?)
        errors << "Independent Event Dates+Price+Location fingerprint multisets differ"
      end
      composite = {
        "status" => errors.empty? ? "equal" : "needs_review",
        "unmatched_fr" => unmatched_fr, "unmatched_en" => unmatched_en,
        "unique_fr" => left.size, "unique_en" => right.size,
        "duplicate_fr" => left.values.sum { |v| [v - 1, 0].max },
        "duplicate_en" => right.values.sum { |v| [v - 1, 0].max }
      }
      Result.new(status: errors.empty? ? "passed" : "needs_review", counts: counts,
        properties: coverage, composite: composite, errors: errors.uniq)
    end

    def self.candidate_events(run, language, extra, errors)
      details = run.details
      return [] unless details.is_a?(Hash) && details.dig("snapshot", "candidates").is_a?(Array)
      candidates = details.dig("snapshot", "candidates")
      excluded = details["excluded_urls"] || []
      return [] unless excluded.is_a?(Array)
      events = candidates.reject { |candidate| excluded.include?(candidate["discovered_url"]) }
      expected_urls = events.map { |candidate| candidate["discovered_url"] }
      unless extra.is_a?(Hash) && extra.keys.sort == expected_urls.sort &&
          events.all? { |candidate| candidate["language"] == language }
        errors << "#{language.upcase}: property evidence URLs do not exactly cover its current ResourceList"
        return []
      end
      events
    end
    private_class_method :candidate_events
  end
end
