# frozen_string_literal: true

require "bigdecimal"
require "json"

module ResourceLists
  # Compare selected, previously saved, language-neutral values. Observed
  # agreement on established EN/FR RDF pairs is evidence for regression
  # parity, NEVER authority to pair unrelated Event identities.
  class BilingualPropertyAudit
    CANDIDATES = %w[Dates Price].freeze # Retain existing two-property API default.
    SUPPORTED = %w[Dates Price Location].freeze
    COMPOSITE = %w[Dates Price Location].freeze
    MIN_PAIRS = 2
    Result = Data.define(:status, :event_counts, :properties, :warnings, :composite)

    def self.learn(snapshot:, properties: CANDIDATES, min_pairs: MIN_PAIRS)
      raise ArgumentError, "min_pairs must be positive" unless min_pairs.is_a?(Integer) && min_pairs.positive?
      validate_properties!(properties)
      grouped = event_rows(snapshot).group_by { |row| row.fetch("rdf_uri") }
      pairs = grouped.values.filter_map do |rows|
        languages = rows.map { |row| row["language"] }.sort
        [rows.find { |row| row["language"] == "fr" }, rows.find { |row| row["language"] == "en" }] if languages == %w[en fr]
      end
      selected = sources(snapshot)
      properties.to_h do |property|
        observations = pairs.map do |fr, en|
          left = value(fr, property, selected)
          right = value(en, property, selected)
          left.nil? || right.nil? ? :missing : left == right ? :equal : :different
        end
        equal = observations.count(:equal)
        different = observations.count(:different)
        missing = observations.count(:missing)
        status = if pairs.size < min_pairs
          "insufficient_pairs"
        elsif equal == pairs.size
          "observed_invariant"
        else
          "not_demonstrated"
        end
        [property, { "status" => status, "pairs" => pairs.size, "equal" => equal,
          "different" => different, "missing_or_ambiguous" => missing }]
      end
    end

    def self.compare(fr_snapshot:, en_snapshot:, learned: nil, properties: CANDIDATES)
      validate_properties!(properties)
      fr = event_rows(fr_snapshot).select { |row| row["language"] == "fr" }
      en = event_rows(en_snapshot).select { |row| row["language"] == "en" }
      warnings = []
      warnings << "Different Event counts" unless fr.size == en.size
      warnings << "Empty Event inventory" if fr.empty? || en.empty?
      s_fr = sources(fr_snapshot)
      s_en = sources(en_snapshot)
      reports = properties.to_h do |property|
        left = fr.map { |row| value(row, property, s_fr) }
        right = en.map { |row| value(row, property, s_en) }
        coverage = { "fr" => left.count { |v| !v.nil? }, "en" => right.count { |v| !v.nil? } }
        # Count reasons without echoing private URLs, Statement values, or DSL.
        # A stored EN Event without a selected EN Statement is different from
        # an EN extraction that returned unusable data.
        coverage_reasons = { "fr" => fr.map { |page| value_status(page, property, s_fr) }.tally,
          "en" => en.map { |page| value_status(page, property, s_en) }.tally }
        basis = learned&.dig(property, "status")
        status = if basis && basis != "observed_invariant"
          "not_established"
        elsif left.any?(&:nil?) || right.any?(&:nil?)
          "incomplete"
        elsif left.map { |v| JSON.generate(v) }.sort == right.map { |v| JSON.generate(v) }.sort
          "equal"
        else
          "different"
        end
        warnings << "#{property}: #{status}" unless status == "equal"
        [property, { "status" => status, "coverage" => coverage,
          "coverage_reasons" => coverage_reasons, "learned_status" => basis }]
      end
      composite = compare_fingerprints(fr: fr, en: en, fr_sources: s_fr, en_sources: s_en,
        properties: properties, learned: learned)
      warnings << "Per-Event #{properties.join('+')} fingerprints: #{composite.fetch('status')}" unless
        composite.fetch("status") == "equal"
      Result.new(status: warnings.empty? ? "consistent" : "needs_review",
        event_counts: { fr: fr.size, en: en.size }, properties: reports, warnings: warnings,
        composite: composite)
    end

    # Compare complete per-Event fingerprints, not the three independently
    # sorted property lists. Equal Dates, Price and Location distributions can
    # hide values swapped between different Events.
    def self.compare_fingerprints(fr:, en:, fr_sources:, en_sources:, properties:, learned:)
      fingerprints = lambda do |pages, source_index|
        pages.map do |page|
          parts = properties.map { |property| value(page, property, source_index) }
          parts.any?(&:nil?) ? nil : JSON.generate(parts)
        end
      end
      left = fingerprints.call(fr, fr_sources)
      right = fingerprints.call(en, en_sources)
      missing = { "fr" => left.count(nil), "en" => right.count(nil) }
      basis_ok = learned.nil? || properties.all? { |property| learned.dig(property, "status") == "observed_invariant" }
      status = if !basis_ok
        "not_established"
      elsif missing.values.any?(&:positive?)
        "incomplete"
      elsif left.sort == right.sort
        "equal"
      else
        "different"
      end
      fr_counts = left.compact.tally
      en_counts = right.compact.tally
      unmatched_fr = fr_counts.sum { |key, number| [number - en_counts.fetch(key, 0), 0].max }
      unmatched_en = en_counts.sum { |key, number| [number - fr_counts.fetch(key, 0), 0].max }
      { "status" => status, "properties" => properties,
        "missing" => missing, "unmatched_fr" => unmatched_fr, "unmatched_en" => unmatched_en,
        "unique_fr" => fr_counts.size, "unique_en" => en_counts.size,
        "duplicate_fr" => fr_counts.values.sum { |count| [count - 1, 0].max },
        "duplicate_en" => en_counts.values.sum { |count| [count - 1, 0].max } }
    end
    private_class_method :compare_fingerprints

    # Reuse exactly the same numeric Price / resolved Location normalization
    # for independently extracted QA evidence; no stored Statement required.
    def self.normalize_value(property, cache)
      validate_properties!([property])
      normalized(property, cache)
    end

    def self.validate_properties!(properties)
      raise ArgumentError, "Unsupported neutral property" unless
        properties.is_a?(Array) && properties.any? && properties.uniq.size == properties.size && (properties - SUPPORTED).empty?
    end
    private_class_method :validate_properties!

    def self.event_rows(snapshot)
      raise ArgumentError, "Invalid original snapshot" unless snapshot.is_a?(Hash) &&
        snapshot["version"] == 1 && snapshot["webpages"].is_a?(Array) &&
        snapshot["sources"].is_a?(Array)
      snapshot.fetch("webpages").select { |row| row["class"] == "Event" }
    end
    private_class_method :event_rows

    def self.sources(snapshot)
      snapshot.fetch("sources").index_by { |row| row.fetch("id") }
    end
    private_class_method :sources

    # Explain missing selected values without inventing EN data from the FR
    # counterpart or from unselected Source/Statement alternatives.
    def self.value_status(page, property, sources)
      matches = page.fetch("statements").select do |row|
        source = sources[row["source_id"]]
        source && source["property"] == property
      end
      return "no_statement" if matches.empty?
      matches.select! { |row| sources.fetch(row.fetch("source_id"))["selected"] }
      return "source_not_selected" if matches.empty?
      matches.select! { |row| row["selected_individual"] }
      return "statement_not_selected" if matches.empty?
      return "multiple_selected_statements" unless matches.one?
      return "statement_not_ok" unless %w[ok updated].include?(matches.first["status"])
      return "invalid_or_empty_cache" if normalized(property, matches.first["cache"]).nil?

      "usable"
    end
    private_class_method :value_status

    def self.value(page, property, sources)
      matching = page.fetch("statements").select do |row|
        source = sources[row["source_id"]]
        source && source["selected"] && source["property"] == property && row["selected_individual"]
      end
      return nil unless matching.one?
      statement = matching.first
      return nil unless %w[ok updated].include?(statement["status"])

      normalized(property, statement["cache"])
    end
    private_class_method :value

    def self.normalized(property, cache)
      case property
      when "Dates"
        SavedEventDates.parse(cache)&.fetch(:date_values)
      when "Price"
        # Footlight Price is a NUMBER or an ARRAY OF NUMBERS, not Offer JSON.
        # Normalize [17.00, 22] and [22, 17] identically; treat 17 == [17].
        # Retain multiplicity: [17, 17] != [17].
        parsed = JSON.parse(cache)
        numbers = parsed.is_a?(Array) ? parsed : [parsed]
        # A successfully saved, selected empty array means the site has no
        # published Price. It is a *known empty value*, unlike a missing,
        # failing or unselected Statement (which remains unknown).
        return [] if numbers.empty?
        return nil if numbers.length > 100
        return nil unless numbers.all? do |v|
          v.is_a?(Numeric) || (v.is_a?(String) && v.match?(/\A-?\d+(?:\.\d+)?\z/))
        end
        numbers.map { |v| BigDecimal(v.to_s) }.sort.map { |number| number.to_s("F") }
      when "Location"
        # Footlight's xsd:anyURI cache carries language-dependent search text
        # and labels alongside selected Place URIs. Compare ONLY resolved URIs.
        # Never call a textual location search a verified common venue.
        return nil if JsonUriWrapper.check_for_multiple_missing_links(cache)
        uris = JsonUriWrapper.extract_uris_from_cache(cache)
        return nil unless uris.is_a?(Array) && uris.any? &&
          uris.all? { |uri| uri.is_a?(String) && uri.match?(/\A(?:https?:\/\/|footlight:|adr:)/) }
        uris.map { |uri| uri.sub(/\Afootlight:/, "http://kg.footlight.io/resource/") }.sort
      end
    rescue JSON::ParserError, ArgumentError, TypeError, FloatDomainError, NoMethodError
      nil
    end
    private_class_method :normalized
  end
end
