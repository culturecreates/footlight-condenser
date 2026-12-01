# frozen_string_literal: true

require "json"

module ResourceLists
  # Read-only analysis of saved Event Statements. Learn *candidate* language-
  # independent properties from vetted (shared-RDF-identity) EN/FR pairs,
  # then compare their complete FR/EN value multisets. Neither matching
  # properties nor matching global lists authorizes assigning RDF identities.
  class BilingualPropertyInvariants
    MIN_PAIRS = 3
    # Only structured datatype values are candidates: translated text labels,
    # titles and descriptions must not become invariants by coincidence.
    STRUCTURED_TYPES = %w[anyURI date dateTime time gYear gYearMonth duration boolean
      integer int long decimal double float nonNegativeInteger positiveInteger].freeze
    Result = Data.define(:status, :event_pages, :vetted_pairs, :ambiguous_groups, :properties) do
      def to_h
        { status: status, event_pages: event_pages, vetted_pairs: vetted_pairs,
          ambiguous_groups: ambiguous_groups, properties: properties }
      end
    end

    def self.call(snapshot:, min_pairs: MIN_PAIRS)
      raise ArgumentError, "Unsupported Website snapshot" unless snapshot.is_a?(Hash) &&
        snapshot["version"] == 1 && snapshot["sources"].is_a?(Array) && snapshot["webpages"].is_a?(Array)
      raise ArgumentError, "min_pairs must be positive" unless min_pairs.is_a?(Integer) && min_pairs.positive?

      sources = snapshot.fetch("sources").index_by { |source| source.fetch("id") }
      events = snapshot.fetch("webpages").select { |page|
        page["class"] == "Event" && %w[en fr].include?(page["language"])
      }
      grouped = events.group_by { |page| page.fetch("rdf_uri") }
      pairs = grouped.values.select { |pages| pages.size == 2 && pages.map { |p| p["language"] }.sort == %w[en fr] }
      ambiguous = grouped.values.count { |pages| pages.size > 1 &&
        !(pages.size == 2 && pages.map { |page| page["language"] }.sort == %w[en fr]) }

      # Keep a record of every structured property found in the snapshot,
      # including those with missing data, rather than only reporting successes.
      properties = sources.values.select { |source| source["class"] == "Event" && source["selected"] }
        .filter_map do |source|
          label = source["property"]
          datatype = source.dig("property_attributes", "value_datatype").to_s.split(/[:#]/).last
          [label, datatype] if label == "Dates" || STRUCTURED_TYPES.include?(datatype)
        end.uniq.sort

      observed = events.to_h do |page|
        by_label = Hash.new { |hash, key| hash[key] = [] }
        page.fetch("statements").each do |row|
          source = sources[row["source_id"]]
          next unless source && source["selected"] && row["selected_individual"] &&
            %w[ok updated].include?(row["status"]) &&
            (source["language"].blank? || source["language"] == page["language"])
          by_label[source["property"]] << row["cache"]
        end
        [page.fetch("id"), by_label]
      end

      rows = properties.map do |label, datatype|
        agreement = 0
        mismatch = 0
        missing_one = 0
        missing_both = 0
        ambiguous_values = 0
        pairs.each do |pages|
          sides = pages.index_by { |page| page.fetch("language") }
          fr = extract(observed.fetch(sides.fetch("fr").fetch("id"))[label], label)
          en = extract(observed.fetch(sides.fetch("en").fetch("id"))[label], label)
          if fr == :ambiguous || en == :ambiguous
            ambiguous_values += 1
          elsif fr.nil? && en.nil?
            missing_both += 1
          elsif fr.nil? || en.nil?
            missing_one += 1
          elsif fr == en
            agreement += 1
          else
            mismatch += 1
          end
        end

        language_lists = %w[fr en].to_h do |language|
          entries = events.select { |page| page["language"] == language }
          values = entries.map { |page| extract(observed.fetch(page.fetch("id"))[label], label) }
          valid = values.reject { |value| value.nil? || value == :ambiguous }
          [language, { "event_pages" => entries.length, "present" => valid.length,
            "missing" => values.count(&:nil?), "ambiguous" => values.count(:ambiguous),
            "values" => valid.map { |value| JSON.generate(value) }.sort }]
        end
        fr_list = language_lists.fetch("fr")
        en_list = language_lists.fetch("en")
        distribution_equal = fr_list.fetch("event_pages") == en_list.fetch("event_pages") &&
          fr_list.fetch("present") == en_list.fetch("present") &&
          fr_list.fetch("missing") == en_list.fetch("missing") &&
          fr_list.fetch("ambiguous").zero? && en_list.fetch("ambiguous").zero? &&
          fr_list.fetch("values") == en_list.fetch("values")
        # No private values/URLs/Source algorithms in the result.
        property_status = if mismatch.positive? || missing_one.positive? || ambiguous_values.positive?
          "disagrees"
        elsif agreement >= min_pairs
          "candidate_invariant"
        else
          "insufficient_vetted_pairs"
        end
        { "property" => label, "datatype" => datatype,
          "status" => property_status, "agreed_pairs" => agreement,
          "mismatched_pairs" => mismatch, "one_language_missing_pairs" => missing_one,
          "both_missing_pairs" => missing_both, "ambiguous_pairs" => ambiguous_values,
          "distribution_equal" => distribution_equal,
          "fr_count" => fr_list.fetch("event_pages"), "en_count" => en_list.fetch("event_pages"),
          "fr_present" => fr_list.fetch("present"), "en_present" => en_list.fetch("present") }
      end

      Result.new(status: pairs.empty? ? "no_vetted_pairs" : "profiled",
        event_pages: events.length, vetted_pairs: pairs.length,
        ambiguous_groups: ambiguous, properties: rows)
    end

    def self.extract(values, label)
      return nil if values.nil? || values.empty?
      return :ambiguous unless values.one?
      raw = values.first
      return nil if raw.nil? || raw.to_s.empty?
      if label == "Dates"
        dates = SavedEventDates.parse(raw)
        return :ambiguous unless dates
        return dates.fetch(:date_values)
      end
      parsed = JSON.parse(raw)
      normalize(parsed)
    rescue JSON::ParserError
      normalize(raw)
    end
    private_class_method :extract

    def self.normalize(value)
      case value
      when Array then value.map { |item| normalize(item) }.sort_by { |item| JSON.generate(item) }
      when Hash then value.keys.sort.to_h { |key| [key, normalize(value.fetch(key))] }
      when String then value.sub(/\Afootlight:/, "http://kg.footlight.io/resource/")
      else value
      end
    end
    private_class_method :normalize
  end
end
