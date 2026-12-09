# frozen_string_literal: true

module ResourceLists
  # Historical lifecycle rules are independent of EN/FR identity pairing.
  # A missing Date, expired archive_date or absence from an XML feed is never
  # evidence by itself that an Event is past.
  module HistoricalExclusion
    RETRY_AFTER = 7.days
    ProtectedIdentity = Class.new(ArgumentError)

    # Established ownership remains authoritative even when pairing is OFF.
    # This reads selected saved Dates only; it neither reconciles nor fetches.
    def self.protection_reason(website:, url:, at: Time.current, lock: false)
      owners = website.webpages.event_pages.where(url: url)
      owners = lock ? owners.lock("FOR UPDATE OF webpages").to_a : owners.to_a
      return if owners.empty?

      # A shared URI provides veto evidence, never permission to pair or merge.
      identities = owners.map(&:rdf_uri).reject(&:blank?)
      pages = website.webpages.event_pages.where("webpages.id IN (?) OR webpages.rdf_uri IN (?)",
        owners.map(&:id), identities).order(:id)
      pages = lock ? pages.lock("FOR UPDATE OF webpages").to_a : pages.to_a
      rows = Statement.joins(source: :property).where(webpage_id: pages.map(&:id),
        selected_individual: true, properties: { label: "Dates" }).order(:id)
      rows = rows.lock("FOR UPDATE OF statements") if lock
      rows.each do |row|
        dates = SavedEventDates.parse(row.cache)
        if dates && dates[:date_values].any? { |value| Date.iso8601(value[0, 10]) >= at.in_time_zone.to_date }
          return "Established Event identity has selected current or future Dates"
        end
        if row.manual? && (!dates || !row.status.in?(%w[ok updated]))
          return "Established Event identity has unverified reviewed Dates"
        end
      end
      # An independent saved-document observation can establish future Dates
      # before ordinary extraction has refreshed selected Event Statements.
      # It is veto evidence only, never permission to merge Event identities.
      independent = website.resource_list_date_evidences.where(url: pages.map(&:url), status: "dated").to_a
      if independent.any?
        digest = DiscoveryConfiguration.digest(website)
        independent.each do |row|
          verified = if row.evidence.to_h.key?("lifecycle")
            row.configuration_digest == digest && EventLifecycle::Evidence.current?(row.evidence, at: at)
          else
            row.current?(digest, at: at)
          end
          dates = SavedEventDates.parse(JSON.generate(row.dates))
          return "Established Event identity has independently verified current or future Dates" if verified && dates &&
            dates[:date_values].any? { |value| Date.iso8601(value[0, 10]) >= at.in_time_zone.to_date }
        end
      end
      nil
    end

    def self.confirmed_past?(probe, today: Time.zone.today)
      return false unless probe && %w[dated undated].include?(probe.status.to_s)
      return false if (probe.status.to_s == "dated" && Array(probe.dates).empty?) ||
        (probe.status.to_s == "undated" && Array(probe.dates).any?)
      evidence = probe.evidence.to_h.with_indifferent_access
      if (decision = evidence[:lifecycle])
        policy = evidence[:policy]
        return false unless decision[:decision] == "exclude" && decision[:policy_digest].present? &&
          policy && policy[:digest] == decision[:policy_digest]
        config = policy[:configuration]
        return false unless config && config[:mode].in?(%w[publisher_marker past_dates])
        if config[:mode] == "past_dates"
          return false unless probe.status.to_s == "dated" && Array(probe.dates).any?
        else
          return false unless evidence.dig(:past_event, :kind) == "site_past_event_marker"
          return false if probe.status.to_s == "undated" && config[:undated] != "allow_with_marker"
        end
      else
        # Compatibility for explicitly supplied diagnostic probes/old fixtures.
        # Production saved-document probes always include the YAML decision.
        return false unless evidence.dig(:past_event, :kind) == "site_past_event_marker"
      end

      Array(probe.dates).all? { |value| Date.iso8601(value.to_s[0, 10]) < today }
    rescue Date::Error, TypeError
      false
    end

    # Caller must provide either a freshly verified positive probe or a
    # still-current previously recorded receipt. Writes stay inside the
    # caller's Website transaction when used by the coordinated importer.
    def self.archive!(website:, url:, language:, digest:, probe: nil, receipt: nil, at: Time.current)
      website.with_lock do
        reason = protection_reason(website: website, url: url, at: at, lock: true)
        raise ProtectedIdentity, reason if reason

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
end
