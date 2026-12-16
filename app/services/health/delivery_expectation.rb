# frozen_string_literal: true

require "set"

module Health
  # Scheduled artifact-level import acknowledgement, not graph certification.
  # Evaluate even when the scheduler never ran or no Messages exist.
  module DeliveryExpectation
    GRACE = 2.hours
    CODE = "artsdata_acknowledgement_overdue".freeze
    STAGING_SCOPE_KEY = "ARTSDATA_DELIVERY_EXPECTED_SEEDURLS".freeze

    # An expectation is a read-only diagnostic policy, not a publication grant.
    # Staging must explicitly name each artifact; no wildcard or mode-based inference.
    def self.expectation_modes(sites)
      staging = Distillator::TransitionRuntime.staging?
      production = Distillator::PublicationPolicy.production_environment? && !staging
      scope = staging ? ENV.fetch(STAGING_SCOPE_KEY, "").split(/[\s,]+/).reject(&:blank?).to_set : Set.new
      sites.to_h do |site|
        mode = if !PortfolioScope.eligible?(site)
          nil
        elsif production
          "production"
        elsif staging && scope.include?(site.seedurl)
          "staging_check"
        end
        [site.id, mode]
      end
    end
    private_class_method :expectation_modes

    def self.call(website:, as_of: Time.current)
      for_websites([website], as_of: as_of).fetch(website.id)
    end

    def self.for_websites(websites, as_of: Time.current)
      sites = websites.to_a
      modes = expectation_modes(sites)
      eligible = sites.select { |site| modes[site.id] && site.refresh_scheduled? }
      receipts = Message.where(artifact: eligible.map(&:seedurl), created_at: ..as_of)
        .where("message ILIKE ? AND message ~ ?", "Artsdata import result:%", DeliveryReceipt::SUCCESS_PATTERN)
        .order(Arel.sql("artifact, created_at DESC, id DESC"))
        .pluck(Arel.sql("DISTINCT ON (artifact) artifact"), :id, :created_at)
        .index_by(&:first)
      sites.to_h do |site|
        result = if site.test_copy_of_website_id.present?
          { state: "not_applicable", reason: "QA copy" }
        elsif site.operational_status != "active"
          { state: "suspended", reason: "Website inactive" }
        elsif !modes[site.id]
          { state: "not_applicable", reason: "No Artsdata delivery expectation configured for this Website in this environment" }
        elsif !site.refresh_scheduled? || site.seedurl.blank?
          { state: "not_scheduled", reason: "No executable publication schedule" }
        else
          assess(site, receipts[site.seedurl], as_of)
        end
        mode = modes[site.id]
        if mode == "staging_check"
          result[:reason] ||= "Staging expectation check; publication authorization and callback origin are separate."
          result[:summary] = "Staging expectation check: #{result[:summary]} Callback origin is unverified." if result[:summary]
        end
        [site.id, result.merge(expectation_mode: mode, as_of: as_of, grace_seconds: GRACE.to_i,
          basis: "configured_schedule_and_retained_artifact_import_callback", dataset_lineage: "unverified")]
      end
    end

    def self.assess(site, receipt, now)
      latest = latest_slot(site, now)
      matured = latest_slot(site, now - GRACE)
      last_success = receipt&.last
      # Do not manufacture obligations predating the Website.
      matured = nil if matured && site.created_at && matured < site.created_at
      latest = nil if latest && site.created_at && latest < site.created_at
      # Keep a previous missed deadline red during the next slot's grace.
      overdue = matured && (!last_success || last_success < matured)
      slot = overdue ? matured : latest
      confirmed = slot && last_success && last_success >= slot
      state = overdue ? "overdue" : confirmed ? "acknowledged" : slot ? "awaiting" : "not_due"
      deadline = slot && slot + GRACE
      summary = if overdue
        "Artsdata import acknowledgement overdue since #{deadline.iso8601}. No successful import callback recorded for the expected delivery window."
      end
      { state: state, scheduled_at: slot, deadline: deadline, latest_scheduled_at: latest,
        last_successful_import_at: last_success, last_successful_import_message_id: receipt&.fetch(1), summary: summary,
        late: confirmed && last_success > deadline }
    end
    private_class_method :assess

    # The persisted scheduling marker anchors the interval, not success.
    # The scheduler stores the UTC clock and counts Rails-zone calendar days.
    # Grace is elapsed time, including across calendar midnight and DST.
    def self.latest_slot(site, cutoff)
      anchor = site.last_refresh.in_time_zone.to_date
      date = cutoff.in_time_zone.to_date
      interval = site.schedule_every_days.to_i
      date = anchor + ((date - anchor).to_i.div(interval) * interval)
      slot = slot_on(site, date)
      slot > cutoff ? slot_on(site, date - interval) : slot
    end
    private_class_method :latest_slot

    def self.slot_on(site, date)
      clock = site.schedule_time.utc
      utc = Time.utc(date.year, date.month, date.day, clock.hour, clock.min)
      delta = (date - utc.in_time_zone.to_date).to_i
      (utc + delta.days).in_time_zone
    end
    private_class_method :slot_on
  end
end
