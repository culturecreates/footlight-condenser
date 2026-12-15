# frozen_string_literal: true

module Distillator
  # Complete saved configuration inventory, not a refresh, audit or activity
  # classification procedure. Display categories never change admission.
  class OperationalWebsiteInventory
    def self.call(as_of: Time.current)
      new(as_of).call
    end

    def initialize(as_of)
      @as_of = as_of
    end

    def call
      sites = Website.order(Arel.sql("LOWER(COALESCE(name, '')), id")).to_a
      cycles = latest_cycles(sites)
      tasks = RefreshTask.where(cycle_id: cycles.values.map(&:id)).group(:cycle_id, :status).count
      task_counts = tasks.group_by { |(cycle_id, _), _| cycle_id }
      callbacks = latest_imports(sites)
      rows = sites.map do |site|
        cycle = cycles[site.id]
        counts = task_counts.fetch(cycle&.id, []).to_h { |(_, status), count| [status, count] }
        interval = site.schedule_every_days
        clock = site.schedule_time
        marker = site.last_refresh
        configured = interval.to_i.positive? && clock.present? && marker.present?
        cohort_keys = site.distillator_cohort_memberships.map { |membership| membership.fetch(:key) }
        { website_id: site.id, name: site.name, seedurl: site.seedurl,
          operational_status: site.operational_status, display_category: WebsiteIndexGroups.category(site).to_s,
          qa_copy_of_id: site.test_copy_of_website_id, preferred: site.preferred?,
          transition_mode: site.distillator_mode, monitoring_configured: site.monitorable,
          client: cohort_keys.include?("client_sites"), business_importance: site.business_importance,
          business_weight: Health::OperationalOrder.business_weight(client: cohort_keys.include?("client_sites"), importance: site.business_importance), lavitrine: cohort_keys.include?("lavitrine_pipeline"),
          cohort_keys: cohort_keys, portfolio_eligible: Health::PortfolioScope.eligible?(site),
          schedule_configuration: configured ? "configured" : interval.nil? || interval.zero? ? "not_configured" : "incomplete",
          interval_days: interval, clock_utc: clock&.utc&.strftime("%H:%M"),
          scheduler_eligible: site.refresh_scheduled?, last_scheduled_at: marker,
          latest_cycle_id: cycle&.id, latest_cycle_kind: cycle&.operation_kind, latest_cycle_status: cycle&.status,
          latest_cycle_updated_at: cycle&.updated_at, latest_cycle_completed_at: cycle&.completed_at,
          latest_cycle_task_counts: counts, open_cycle: cycle && RefreshCycle::OPEN.include?(cycle.status),
          last_successful_import_at: callbacks[site.seedurl],
          delivery_lineage: "unverified" }
      end
      { as_of: @as_of, environment: Rails.env.to_s, calendar_timezone: Time.zone.name,
        basis: "saved_configuration_and_retained_operation_receipts",
        total: rows.size, activity_counts: rows.group_by { |row| row[:operational_status] }.transform_values(&:size),
        rows: rows }
    end

    private

    def latest_cycles(sites)
      RefreshCycle.where(website_id: sites.map(&:id))
        .select(Arel.sql("DISTINCT ON (website_id) distillator_refresh_cycles.*"))
        .order(Arel.sql("website_id, id DESC")).index_by(&:website_id)
    end

    def latest_imports(sites)
      Message.where(artifact: sites.reject { |site| site.test_copy_of_website_id.present? }.map(&:seedurl), created_at: ..@as_of)
        .where("message ILIKE ? AND message ~ ?", "Artsdata import result:%", Health::DeliveryReceipt::SUCCESS_PATTERN)
        .group(:artifact).maximum(:created_at)
    end
  end
end
