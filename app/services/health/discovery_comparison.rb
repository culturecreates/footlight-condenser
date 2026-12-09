module Health
  # Read-only comparison of adjacent retained ordinary discovery receipts.
  # Never silently skip a failed attempt to substitute a successful capture.
  class DiscoveryComparison
    MAX_CANDIDATES = ResourceLists::DynamicDiscovery::MAX_RECORDS
    MAX_SOURCE_ENTRIES = 1_000
    COMPLETE = %w[complete_capture no_event_discovery].freeze
    MANIFEST_KEY = %w[resource_list_webpage_id owner_website_id role].freeze
    SOURCE_FIELDS = %w[source_id property_id language requested_render_js basis algorithm_digest
      prepared_steps_digest fixed_value_digest].freeze

    def self.call(website:, run_id:)
      scope = website.resource_list_refresh_runs
      current = scope.find(run_id)
      prior = scope.where("id < ?", current.id).order(id: :desc).first
      new(current, prior).call
    end

    def initialize(current, prior)
      @current, @prior = current, prior
    end

    def call
      after = evidence(@current)
      before = evidence(@prior)
      report = { basis: "adjacent_retained_discovery_receipts", before: before[:summary], after: after[:summary],
        causality: "unverified", publisher_catalogue_completeness: "unverified",
        candidate_comparison: { state: "unverified", reason: "capture_evidence_unavailable" },
        prepared_source_comparison: { state: "unverified" } }
      return report unless before[:valid] && after[:valid]

      report[:prepared_source_comparison] = compare_sources(before[:manifest], after[:manifest])
      if before[:configuration_digest] && after[:configuration_digest]
        report[:recorded_configuration_changed] = before[:configuration_digest] != after[:configuration_digest]
      end
      reason = if !before[:complete] || !after[:complete]
        "incomplete_capture"
      elsif before[:scope].blank? || after[:scope].blank?
        "list_scope_unavailable"
      elsif before[:scope] != after[:scope]
        "different_list_scope"
      end
      if reason
        report[:candidate_comparison][:reason] = reason
        return report
      end

      a, b = before[:candidates], after[:candidates]
      common = a.keys & b.keys
      report[:candidate_comparison] = { state: "observed", scope: "same_recorded_list_owners_and_languages",
        unit: "language_url_pairs", before: a.size, after: b.size, net: b.size - a.size,
        newly_observed: (b.keys - a.keys).size, no_longer_observed: (a.keys - b.keys).size,
        retained: common.size, changed_proposed_identity: common.count { |key| a[key] != b[key] } }
      report
    end

    private

    def evidence(run)
      return { summary: nil } unless run

      summary = { run_id: run.id, status: run.status, recorded_at: run.updated_at.iso8601(6),
        capture_state: "unverified", captured_candidate_entries: nil }
      payload = run.details["snapshot"]
      return { summary: summary } unless payload.is_a?(Hash) && payload["version"] == 1 &&
        payload["website_id"] == run.website_id && payload["candidates"].is_a?(Array) &&
        payload["candidates"].size <= MAX_CANDIDATES

      snapshot = ResourceLists::DiscoverySnapshot.from_h(payload)
      valid_candidates = snapshot.candidates.all? do |row|
        [row.language, row.discovered_url, row.proposed_rdf_uri].all? { |value| value.is_a?(String) && value.present? }
      end
      return { summary: summary } unless valid_candidates
      candidates = snapshot.candidates.to_h { |row| [[row.language, row.discovered_url], row.proposed_rdf_uri] }
      return { summary: summary } unless candidates.size == snapshot.candidates.size

      pages = payload["pages"]
      scope = if pages.is_a?(Array) && pages.any? && pages.all? { |page| page.is_a?(Hash) }
        keys = pages.map { |page| page.values_at("webpage_id", "owner_website_id", "language") }.uniq
        keys.sort if keys.all? { |id, owner, language| id.is_a?(Integer) && owner.is_a?(Integer) && language.is_a?(String) && language.present? }
      end
      manifest = payload["prepared_source_manifest"]
      manifest = nil unless valid_manifest?(manifest)
      summary.merge!(capture_state: snapshot.status, captured_candidate_entries: candidates.size)
      digest = payload["configuration_digest"]
      { summary: summary, valid: true, candidates: candidates,
        complete: COMPLETE.include?(snapshot.status), scope: scope,
        configuration_digest: (digest if digest.to_s.match?(/\A[0-9a-f]{64}\z/)), manifest: manifest }
    rescue ArgumentError, KeyError, TypeError, NoMethodError
      { summary: summary }
    end

    def valid_manifest?(manifest)
      manifest.is_a?(Hash) && manifest["version"] == 1 && manifest["basis"] == "prepared_source_inputs" &&
        manifest["entries"].is_a?(Array) && manifest["entries"].size <= MAX_SOURCE_ENTRIES &&
        manifest["digest"] == ResourceLists::DiscoverySnapshot.digest_for(manifest) &&
        manifest["entries"].all? do |entry|
          entry.is_a?(Hash) && entry["resource_list_webpage_id"].is_a?(Integer) &&
            entry["owner_website_id"].is_a?(Integer) && entry["role"].is_a?(String) && entry["role"].present?
        end
    end

    def compare_sources(before, after)
      return { state: "unverified" } unless before && after
      a, b = [before, after].map do |manifest|
        manifest.fetch("entries").index_by { |entry| entry.values_at(*MANIFEST_KEY) }
      end
      return { state: "unverified" } unless a.size == before["entries"].size && b.size == after["entries"].size

      common = a.keys & b.keys
      changes = common.filter_map do |key|
        fields = SOURCE_FIELDS.select { |field| a[key][field] != b[key][field] }
        { resource_list_webpage_id: key[0], owner_website_id: key[1], role: key[2],
          before_source_id: a[key]["source_id"], after_source_id: b[key]["source_id"], fields: fields } if fields.any?
      end
      { state: "observed", unit: "prepared_source_entries", added: (b.keys - a.keys).size,
        removed: (a.keys - b.keys).size, changed: changes.size, changes: changes,
        runner_contract_changed: before["runner_contract"] != after["runner_contract"] }
    end
  end
end
