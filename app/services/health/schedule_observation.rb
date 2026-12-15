module Health
  # Read-only interpretation of current persisted schedule settings.
  # Keep the scheduler's existing elapsed day-boundary / UTC clock rules.
  # A due predicate is not proof a job was missed or a refresh succeeded.
  class ScheduleObservation
    VERSION = 1
    DUE_BASIS = "existing_scheduler_day_boundary_and_utc_hhmm".freeze

    def self.call(website:, as_of: Time.current)
      interval = website.schedule_every_days
      clock = website.schedule_time
      marker = website.last_refresh
      state = if website.test_copy_of_website_id.present?
        "qa"
      elsif website.operational_status == "inactive"
        "suspended"
      elsif interval.nil? || interval == 0
        "inactive"
      elsif website.refresh_scheduled?
        "active"
      else
        "configuration_incomplete"
      end
      eligible = state == "active"
      due = if eligible && marker <= as_of
        # Deliberately mirror ExportGraphToDatabus.check_schedule, including
        # its elapsed-seconds behavior across daylight-saving boundaries.
        days_past = as_of.in_time_zone.at_beginning_of_day - marker.at_beginning_of_day
        days_past >= interval.days && as_of.utc.strftime("%H%M") >= clock.utc.strftime("%H%M")
      end
      { version: VERSION, basis: "current_persisted_schedule", assessed_at: as_of.iso8601(6),
        state: state, operational_status: website.operational_status, automatic_monitoring_eligible: eligible, interval_days: interval,
        scheduled_time_utc: clock&.utc&.strftime("%H:%M"), calendar_timezone: Time.zone.name,
        last_scheduled_refresh_at: marker&.iso8601(6),
        last_refresh_basis: "scheduling_marker_not_completion",
        scheduler_due: due, scheduler_due_basis: DUE_BASIS,
        freshness_target_seconds: (interval.days.to_i * 1.25 if eligible),
        freshness_target_basis: (eligible ? "configured_interval_plus_25_percent_grace" : "no_schedule_target"),
        scheduling_marker_overdue: (marker < as_of - interval.days * 1.25 if eligible),
        automatic_delivery_obligation: eligible ? "scheduled" : "not_scheduled" }
    end
  end
end
