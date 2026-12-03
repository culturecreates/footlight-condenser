# frozen_string_literal: true

module ResourceLists
  # Adapter, not a second pairing algorithm. A current, complete configured
  # discovery snapshot can feed the existing independent Dates verifier before
  # Webpages exist. Saved audit/review decisions remain a separate contract.
  class DiscoveryPairingAudit
    Result = Struct.new(:keyed, :natural, :sources, :snapshot_digest, keyword_init: true)

    def self.call(website:, run:)
      snapshot = run&.details&.fetch("snapshot", nil)
      return nil unless snapshot.is_a?(Hash) && snapshot["version"] == 1 &&
        snapshot["website_id"] == website.id && snapshot["status"] == "complete_capture" &&
        snapshot["errors"] == [] && snapshot["pages"] == run.details["pages"] &&
        snapshot["configuration_digest"] == run.details["configuration_digest"] &&
        snapshot["digest"] == DiscoverySnapshot.digest_for(snapshot)
      preview = DiagnosticPairingPreview.call(website: website, run: run)
      return nil unless preview
      sources = snapshot.fetch("pages").map do |page|
        time = Time.iso8601(page.fetch("fetch").fetch("source_fetched_at"))
        return nil if time < Time.current - StrictPairingVerification::MAX_LIST_AGE || time > Time.current + 1.second
        { id: page.fetch("webpage_id"), language: page.fetch("language"), valid: true, keyed: true,
          errors: [], refreshed_at: time, uri_refreshed_at: time,
          cards: page.fetch("results").fetch("Webpage URL List").fetch("values")
            .zip(page.fetch("results").fetch(page.dig("results", "Pairing Key List") ? "Pairing Key List" : "URI List").fetch("values"))
            .map { |url, key| { url: url, key: key } } }
      end
      Result.new(keyed: preview.comparison, natural: preview.comparison, sources: sources, snapshot_digest: snapshot.fetch("digest"))
    rescue ArgumentError, KeyError, TypeError
      nil
    end
  end
end
