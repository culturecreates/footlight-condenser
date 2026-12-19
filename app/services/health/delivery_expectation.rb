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
      publications = Distillator::Publication.latest_for_websites(eligible, as_of: as_of)
      first_publications = Distillator::Publication.where(website_id: publications.keys, created_at: ..as_of)
        .group(:website_id).minimum(:created_at)
      # Legacy callbacks must not clear a new versioned obligation, even if
      # an old publication's callback arrives after the current deadline.
      legacy = Message.where(artifact: eligible.map(&:seedurl), publication_id: nil, created_at: ..as_of)
        .where("message ~* ?", DeliveryReceipt::SUCCESS_PATTERN)
        .order(Arel.sql("artifact, created_at DESC, id DESC"))
        .pluck(Arel.sql("DISTINCT ON (artifact) artifact"), :id, :created_at).index_by(&:first)
      # Sort by source publication time, not arrival time of the callback:
      # overlapping publications may be acknowledged out of order.
      correlated = Message.joins(:publication).where(distillator_publications: { website_id: publications.keys, created_at: ..as_of },
        created_at: ..as_of).where("messages.message ~* ?", DeliveryReceipt::SUCCESS_PATTERN)
        .where("distillator_publications.submission_attempted_at <= messages.created_at")
        .where("distillator_publications.failure_stage IS DISTINCT FROM ?", "dataset_identity_mismatch")
        .order(Arel.sql("distillator_publications.website_id, distillator_publications.created_at DESC, distillator_publications.id DESC, messages.created_at DESC, messages.id DESC"))
        .pluck(Arel.sql("DISTINCT ON (distillator_publications.website_id) distillator_publications.website_id"),
          "messages.id", "messages.created_at", "distillator_publications.created_at", "distillator_publications.id",
          "distillator_publications.dataset_uri", "distillator_publications.artifact").index_by(&:first)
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
          publication = publications[site.id]
          receipt = correlated[site.id]
          receipt = nil if receipt && receipt[6] != site.seedurl
          if !receipt && !publication
            receipt = legacy[site.seedurl]
          elsif !receipt && (first_at = first_publications[site.id])
            # A pre-cutover success can still satisfy an earlier schedule.
            # Do not attribute any later unscoped callback to a publication.
            receipt = Message.where(artifact: site.seedurl, publication_id: nil, created_at: ..as_of)
              .where("created_at < ? AND message ~* ?", first_at, DeliveryReceipt::SUCCESS_PATTERN)
              .order(created_at: :desc, id: :desc).limit(1).pluck(:artifact, :id, :created_at).first
          end
          assess(site, receipt, as_of).merge(
            dataset_lineage: receipt && receipt[4] ? "publication_scoped_callback" : "unverified",
            successful_import_dataset_uri: receipt && receipt[5],
            latest_publication: publication&.evidence,
            latest_publication_import_acknowledged: publication ? receipt&.[](4) == publication.id : nil)
        end
        mode = modes[site.id]
        if mode == "staging_check"
          result[:reason] ||= "Staging expectation check; publication authorization and callback origin are separate."
          result[:summary] = "Staging expectation check: #{result[:summary]} Callback origin is unverified." if result[:summary]
        end
        [site.id, result.merge(expectation_mode: mode, as_of: as_of, grace_seconds: GRACE.to_i,
          basis: "configured_schedule_and_retained_artifact_import_callback",
          dataset_lineage: result.fetch(:dataset_lineage, "unverified"))]
      end
    end

    def self.assess(site, receipt, now)
      latest = latest_slot(site, now)
      matured = latest_slot(site, now - GRACE)
      last_success = receipt&.fetch(2)
      publication_at = receipt && receipt[3]
      # A callback received today for yesterday's dataset is not proof of
      # delivery of today's scheduled version.
      qualifies = ->(slot) { slot && last_success && last_success >= slot && (!publication_at || publication_at >= slot) }
      # Do not manufacture obligations predating the Website.
      matured = nil if matured && site.created_at && matured < site.created_at
      latest = nil if latest && site.created_at && latest < site.created_at
      # Keep a previous missed deadline red during the next slot's grace.
      overdue = matured && !qualifies.call(matured)
      slot = overdue ? matured : latest
      confirmed = qualifies.call(slot)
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
