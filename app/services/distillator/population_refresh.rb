# frozen_string_literal: true

module Distillator
  # Explicit operator action. The preview is a scope snapshot, not admission.
  # Every Website keeps its independent durable refresh-only cycle. A failure
  # must never adopt, retire or release another Website's obligation.
  module PopulationRefresh
    class ScopeChanged < ArgumentError; end

    def self.sites
      Health::PortfolioScope.select(Website.order(:id).to_a)
    end

    def self.preview
      population = sites
      open = RefreshCycle.where(website_id: population.map(&:id), status: RefreshCycle::OPEN).index_by(&:website_id)
      population.map do |site|
        cycle = open[site.id]
        { website_id: site.id, name: site.name, seedurl: site.seedurl,
          existing_cycle_id: cycle&.id, existing_cycle_status: cycle&.status }
      end
    end

    def self.call(website_ids:, root_url:)
      population = sites
      ids = Array(website_ids).map { |id| Integer(id, exception: false) }
      unless ids.none?(&:nil?) && ids.uniq.size == ids.size && ids.sort == population.map(&:id).sort && ids.any?
        raise ScopeChanged, "Operational population changed or confirmation is incomplete. Review the current scope before requesting refresh."
      end

      started_at = Time.current
      rows = population.map do |site|
        reserved = nil
        begin
          cycle = RefreshCycle.request_refresh_only!(website: site, root_url: root_url, population: true) do |value|
            reserved = value
          end
          result(site, "accepted", cycle.reload)
        rescue ArgumentError, ActiveRecord::RecordNotUnique => error
          existing = reserved || RefreshCycle.find_by(website_id: site.id, status: RefreshCycle::OPEN)
          result(site, reserved ? "queue_error" : existing ? "existing_cycle" : "not_admitted", existing,
            reason: reserved ? "Root dispatch failed; inspect the reserved cycle." :
              existing ? "Existing obligation preserved; inspect or retire explicitly." : "Website not admitted; review current eligibility.")
        rescue StandardError => error
          # A reserved cycle is the recovery anchor. No retry or retirement
          # here. Database outage may also prevent reading the reservation;
          # retain its known ID and do not suppress the other site outcomes.
          Rails.logger.error(event: "population_refresh.site_failed", website_id: site.id,
            cycle_id: reserved&.id, error_class: error.class.name)
          result(site, "queue_error", reserved, reason: "Dispatch failed (#{error.class.name}); inspect before retrying.")
        end
      end
      { started_at: started_at, finished_at: Time.current, operation_kind: "refresh_only",
        publication_authorized: false, requested_count: rows.size, outcomes: rows.group_by { |row| row[:outcome] }.transform_values(&:size),
        rows: rows }
    end

    def self.result(site, outcome, cycle, reason: nil)
      { website_id: site.id, name: site.name, seedurl: site.seedurl, outcome: outcome,
        cycle_id: cycle&.id, cycle_status: cycle&.status, reason: reason }
    end
    private_class_method :result
  end
end
