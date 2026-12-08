# frozen_string_literal: true

module EventLifecycle
  module ScheduledMaintenance
    def self.enqueue!(website)
      return unless website.exclude_past_events?
      readiness = Readiness.call(website)
      unless readiness[:ready]
        Rails.logger.warn(event: "event_lifecycle.maintenance_unconfigured", website_id: website.id)
        return
      end
      run = StoredPageOperation.start!(website: website, mode: "apply", kind: "refresh_guard",
        refresh_cycle_id: Distillator::Pacing::Context.current&.cycle_id)
      return run if run.status == "completed" && run.configuration_digest == Configuration.digest(Configuration.snapshot(website))
      raise Distillator::RefreshCycle::RefreshFailed, "Historical maintenance was not queued" unless Delivery.enqueue!(run)
      run
    end
  end
end
