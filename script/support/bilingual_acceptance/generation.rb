# frozen_string_literal: true
module BilingualAcceptance
  # Use the real bulk export path. If one identity blocks the whole export,
  # bisect only for diagnostics; the resulting component union is explicitly
  # partial and never represented as a successful whole-site export.
  class Generation
    def self.call(identities)
      return { nodes: [], failures: [] } if identities.empty?
      { nodes: JSON.parse(JsonldGenerator.dump_events(identities)), failures: [] }
    rescue NetworkGuard::Blocked, StandardError => error
      if identities.one?
        failure = { "identity" => identities.first, "reason" => "snapshot_export_failed", "class" => error.class.name }
        failure["reason"] = "unrecorded_integration_request_blocked" if error.is_a?(NetworkGuard::Blocked)
        failure["series_counts"] = { "starts" => error.start_dates, "ends" => error.end_dates, "locations" => error.locations } if error.respond_to?(:start_dates)
        { nodes: [], failures: [failure] }
      else
        half = identities.size / 2
        left, right = call(identities.first(half)), call(identities.drop(half))
        { nodes: left.fetch(:nodes) + right.fetch(:nodes), failures: left.fetch(:failures) + right.fetch(:failures) }
      end
    end
  end
end
