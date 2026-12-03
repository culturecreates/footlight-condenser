# frozen_string_literal: true

module ResourceLists
  # Pure preview, never imports or changes RDF identifiers. Existing QA
  # Webpages are authoritative *for their own identities*, but conflicting
  # identities within a verified Drupal node pair must be resolved by review.
  class MeridianQaIdentityReconciliation
    def self.call(cards:, baseline:)
      raise ArgumentError, "Expected Meridian QA baseline" unless baseline.dig("website", "seedurl") == "meridiancentrepointetest-com" &&
        baseline["read_only"] == true && baseline["existing_event_webpage_identities"].is_a?(Array)
      raise ArgumentError, "Expected offline read-only card report" unless cards["read_only"] == true &&
        cards["grouped_node_identities"].is_a?(Hash)

      by_url = baseline.fetch("existing_event_webpage_identities").group_by { |row| row.fetch("url") }
      decisions = cards.fetch("grouped_node_identities").sort.map do |node_id, group|
        rows = group.fetch("entries")
        languages = rows.map { |row| row.fetch("language") }.uniq.sort
        urls = rows.group_by { |row| row.fetch("language") }.transform_values do |items|
          items.map { |item| item.fetch("url") }.uniq
        end
        existing = rows.flat_map do |row|
          by_url.fetch(row.fetch("url"), []).map do |page|
            { url: row.fetch("url"), language: row.fetch("language"),
              webpage_id: page.fetch("webpage_id"), rdf_uri: page.fetch("rdf_uri") }
          end
        end
        unique_existing_ids = existing.map { |row| ResourceLists::MeridianCacheIdentityDiagnostics.expand(row[:rdf_uri]) }.uniq
        complete_bilingual = languages == %w[en fr] && urls.values.all? { |list| list.one? }
        kind = if !complete_bilingual
          "unverified_language_coverage"
        elsif unique_existing_ids.size > 1
          "conflicting_existing_qa_identities"
        elsif unique_existing_ids.one? && existing.map { |row| row[:language] }.uniq.sort == %w[en fr]
          "existing_bilingual_identity_consistent"
        elsif unique_existing_ids.one?
          "partial_existing_identity_needs_review"
        else
          "new_bilingual_identity_needs_approval"
        end
        { node_id: node_id, kind: kind, urls: urls, existing_pages: existing,
          existing_rdf_uri: unique_existing_ids.one? ? unique_existing_ids.first : nil,
          action: "none" }
      end
      # A single current QA URI reused for multiple distinct Drupal nodes
      # would violate the identity partition, even if each pair looks correct.
      reused = decisions.flat_map do |decision|
        decision[:existing_pages].map do |page|
          [ResourceLists::MeridianCacheIdentityDiagnostics.expand(page[:rdf_uri]), decision[:node_id]]
        end
      end.group_by(&:first).filter_map do |uri, rows|
        { rdf_uri: uri, node_ids: rows.map(&:last).uniq.sort } if rows.map(&:last).uniq.size > 1
      end
      { read_only: true, verified_card_node_groups: decisions.size,
        by_kind: decisions.group_by { |row| row[:kind] }.transform_values(&:size),
        decisions: decisions, rdf_uri_reuse_across_drupal_nodes: reused,
        import_authorized: false, rdf_minted: 0,
        note: "No RDF minting, cached URI rewriting, import, or archival decisions; unavailable calendar pages remain unverified." }
    end
  end
end
