# frozen_string_literal: true

module Health
  # Saved processing receipts only. A completed cycle cannot certify origin
  # freshness, Statement accuracy, or Artsdata acknowledgement.
  module RefreshObservation
    def self.call(website:, as_of: Time.current)
      for_websites([website], as_of: as_of).fetch(website.id)
    end

    def self.for_websites(websites, as_of: Time.current)
      sites = websites.to_a
      ids = sites.map(&:id)
      # A manual publication with no tracked refresh work is not refresh evidence.
      cycles = Distillator::RefreshCycle.where(website_id: ids, created_at: ..as_of, updated_at: ..as_of)
        .where("operation_kind = 'refresh_only' OR status IN ('building','running','blocked') OR EXISTS (SELECT 1 FROM distillator_refresh_tasks t WHERE t.cycle_id = distillator_refresh_cycles.id)")
        .select(Arel.sql("DISTINCT ON (website_id) distillator_refresh_cycles.*"))
        .order(Arel.sql("website_id, id DESC")).index_by(&:website_id)
      tasks = Distillator::RefreshTask.where(cycle_id: cycles.values.map(&:id))
      counts = tasks.group(:cycle_id, :status).count.group_by { |(cycle_id, _), _| cycle_id }
      completions = tasks.where(status: Distillator::RefreshTask::COMPLETED).group(:cycle_id).maximum(:completed_at)
      discovery_patterns = DiscoveryFailurePattern.for_cycles(cycles.values, as_of: as_of)
      sites.to_h do |site|
        cycle = cycles[site.id]
        states = counts.fetch(cycle&.id, []).to_h { |(_, state), count| [state, count] }
        schedule = ScheduleObservation.call(website: site, as_of: as_of)
        target = schedule[:freshness_target_seconds]
        pending = states.except(*Distillator::RefreshTask::COMPLETED).values.sum
        export_failure = cycle&.error_message.to_s.start_with?("Export requires review")
        complete = cycle && cycle.queue_completed_at && pending.zero? &&
          (cycle.status.in?(%w[ready exporting exported completed_without_publication]) || (cycle.status == "failed" && export_failure)) &&
          (cycle.refresh_only? ? cycle.refresh_stage == "webpages" && cycle.status == "completed_without_publication" : states.any?)
        completed_at = (completions[cycle.id] || cycle.completed_at) if complete
        state = if cycle.nil?
          "unverified"
        elsif cycle.status == "cancelled"
          "cancelled"
        elsif cycle.status.in?(%w[blocked failed]) && !export_failure
          "blocked"
        elsif complete
          states.fetch("completed_with_issues", 0).positive? ? "completed_with_issues" : "completed"
        elsif cycle.status.in?(%w[building running ready exporting])
          "in_progress"
        else
          "unverified"
        end
        stale = target && completed_at && completed_at < as_of - target
        delayed = target && state == "in_progress" && cycle.created_at < as_of - target
        issue = if state == "blocked"
          { code: "refresh_cycle_blocked", priority: 0, state: "danger",
            summary: "Refresh cycle ##{cycle.id} is #{cycle.status}; inspect incomplete operation work.",
            affected_count: (pending if states.any?), affected_unit: "registered tasks" }
        elsif delayed
          { code: "refresh_cycle_delayed", priority: 0, state: "caution",
            summary: "Refresh cycle ##{cycle.id} remains incomplete beyond the configured freshness target.",
            affected_count: pending, affected_unit: "registered tasks" }
        elsif stale
          { code: "refresh_completion_stale", priority: 0, state: "caution",
            summary: "Latest recorded processing completion predates the configured freshness target; source currency remains unverified." }
        elsif schedule[:scheduling_marker_overdue] && !complete && state != "in_progress"
          { code: "refresh_overdue", priority: 0, state: "caution",
            summary: "Refresh scheduling marker is overdue and current processing completion is not established." }
        end
        issue = issue.merge(observed_at: cycle&.updated_at || site.last_refresh) if issue
        [site.id, { state: state, cycle_id: cycle&.id, cycle_kind: cycle&.operation_kind,
          cycle_status: cycle&.status, cycle_updated_at: cycle&.updated_at, processing_completed_at: completed_at,
          task_counts: states, freshness_target_seconds: target,
          processing_currency: completed_at && target ? stale ? "stale" : "within_target" : "unverified",
          operational_activity: site.operational_status, source_currency: "unverified",
          discovery_failure_pattern: discovery_patterns[cycle&.id],
          issue: issue, basis: "retained_refresh_cycle_and_task_receipts" }]
      end
    end
  end
end
