# frozen_string_literal: true

module ResourceLists
  # Read-only, order-independent FR/EN comparison of saved Event Statements.
  # Designed for real per-Website snapshots under tmp/ and future QA clones.
  # No fetching, reminting, auto-pairing or database writes.
  class SnapshotLanguageParity
    PROPERTIES = %w[Dates Price Location].freeze

    def self.call(snapshot:, properties: PROPERTIES, min_pairs: BilingualPropertyAudit::MIN_PAIRS)
      events = snapshot.fetch("webpages").select { |page| page["class"] == "Event" }
      fr, en = %w[fr en].map do |language|
        snapshot.merge("webpages" => events.select { |page| page["language"] == language })
      end
      groups = events.group_by { |page| page.fetch("rdf_uri") }.values
      paired = groups.count { |group| group.map { |page| page.fetch("language") }.sort == %w[en fr] }
      ambiguous = groups.count { |group| group.size > 2 || group.map { |page| page["language"] }.uniq.size != group.size }
      learned = BilingualPropertyAudit.learn(snapshot: snapshot, properties: properties, min_pairs: min_pairs)
      comparison = BilingualPropertyAudit.compare(fr_snapshot: fr, en_snapshot: en,
        properties: properties, learned: learned)
      not_established = properties.reject { |property| learned.dig(property, "status") == "observed_invariant" }
      status = if paired < min_pairs || not_established.any?
        "insufficient_evidence"
      elsif ambiguous.positive? || comparison.status != "consistent"
        "needs_review"
      else
        "consistent"
      end
      {
        "status" => status,
        "seedurl" => snapshot.fetch("seedurl"),
        "event_webpages" => { "fr" => comparison.event_counts.fetch(:fr), "en" => comparison.event_counts.fetch(:en) },
        "stored_bilingual_pairs" => paired,
        "ambiguous_identity_groups" => ambiguous,
        "source_inventory" => source_inventory(snapshot, properties),
        "invariants" => learned,
        "comparison" => {
          "status" => comparison.status,
          "properties" => comparison.properties,
          "composite" => comparison.composite,
          "warnings" => comparison.warnings
        },
        "note" => "Saved Statement parity only: does not certify fresh HTTP discovery, translation identity or automatic pairing"
      }
    end

    # A Source can be language-specific (en/fr), or shared (language="").
    # Availability is not confirmation that its DSL works on live EN HTML.
    # No Source DSL, Statement cache, URI, or private value is disclosed here.
    def self.source_inventory(snapshot, properties)
      properties.to_h do |property|
        sources = snapshot.fetch("sources").select { |source| source["property"] == property }
        counts = %w[en fr].to_h do |language|
          specific = sources.select { |source| source["language"] == language }
          shared = sources.select { |source| source["language"].to_s.empty? }
          selected_specific = specific.count { |source| source["selected"] }
          selected_shared = shared.count { |source| source["selected"] }
          [language, { "selected_specific" => selected_specific,
            "selected_shared" => selected_shared,
            "effective_source_count" => selected_specific.positive? ? selected_specific : selected_shared,
            "fallback_to_shared" => selected_specific.zero? && selected_shared.positive? }]
        end
        [property, counts]
      end
    end
    private_class_method :source_inventory
  end
end
