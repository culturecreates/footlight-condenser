# frozen_string_literal: true

module ResourceLists
  # Detect an ownership collision when a bilingual website switches its
  # default language. Stored FR and EN Statements may both remain selected;
  # changing Website.default_language does not retire either Statement.
  # This is a read-only, snapshot-based export risk diagnostic.
  class NeutralStatementOwnershipAudit
    PROPERTIES = %w[Dates Price Location].freeze

    def self.call(snapshot:, properties: PROPERTIES)
      raise ArgumentError, "Invalid parity snapshot" unless snapshot.is_a?(Hash) &&
        snapshot["version"] == 1 && snapshot["sources"].is_a?(Array) &&
        snapshot["webpages"].is_a?(Array)
      sources = snapshot.fetch("sources").index_by { |row| row.fetch("id") }
      collision_counts = properties.to_h { |property| [property, 0] }
      missing_counts = properties.to_h { |property| [property, 0] }
      inspected = 0
      snapshot.fetch("webpages").select { |page| page["class"] == "Event" }
        .group_by { |page| page.fetch("rdf_uri") }.each_value do |pages|
          inspected += 1
          properties.each do |property|
            selected = pages.flat_map { |page|
              page.fetch("statements").filter_map do |statement|
                source = sources[statement["source_id"]]
                next unless source && source["selected"] && source["property"] == property &&
                  source["language"].to_s.empty? && statement["selected_individual"]
                { "webpage_id" => page.fetch("id"), "source_id" => source.fetch("id") }
              end
            }
            collision_counts[property] += 1 if selected.size > 1
            missing_counts[property] += 1 if selected.empty?
          end
        end
      { "status" => collision_counts.values.any?(&:positive?) ? "collision" : "no_collision_observed",
        "event_identities" => inspected,
        "duplicate_selected_shared_properties" => collision_counts,
        "identities_without_selected_shared_property" => missing_counts,
        "note" => "Checks selected shared Statements only; not proof of identical JSON-LD or live extraction" }
    end
  end
end
