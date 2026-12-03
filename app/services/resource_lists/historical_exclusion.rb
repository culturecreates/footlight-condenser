# frozen_string_literal: true

module ResourceLists
  # Historical lifecycle rules are independent of EN/FR identity pairing.
  # A missing Date, expired archive_date or absence from an XML feed is never
  # evidence by itself that an Event is past.
  module HistoricalExclusion
    RETRY_AFTER = 7.days

    def self.confirmed_past?(probe, today: Time.zone.today)
      return false unless probe && %w[dated undated].include?(probe.status.to_s)
      return false if (probe.status.to_s == "dated" && Array(probe.dates).empty?) ||
        (probe.status.to_s == "undated" && Array(probe.dates).any?)
      marker = probe.evidence.to_h.with_indifferent_access.dig(:past_event, :kind)
      return false unless marker == "site_past_event_marker"

      Array(probe.dates).all? { |value| Date.iso8601(value.to_s[0, 10]) < today }
    rescue Date::Error, TypeError
      false
    end

    # Caller must provide either a freshly verified positive probe or a
    # still-current previously recorded receipt. Writes stay inside the
    # caller's Website transaction when used by the coordinated importer.
    def self.archive!(website:, url:, language:, digest:, probe: nil, receipt: nil, at: Time.current)
      if receipt
        raise ArgumentError, "Past-event receipt expired or changed" unless receipt.current?(digest, at: at)
      else
        raise ArgumentError, "Positive past-event evidence required" unless confirmed_past?(probe, today: at.in_time_zone.to_date)
        receipt = website.resource_list_exclusions.find_or_initialize_by(url: url)
        receipt.update!(language: language, reason: "past_event", configuration_digest: digest,
          checked_at: at, retry_at: at + RETRY_AFTER, evidence: probe.evidence)
      end

      website.webpages.event_pages.where(url: url).active(at).each do |page|
        page.update!(archive_date: at - 1.second)
      end
      receipt
    end
  end
end
