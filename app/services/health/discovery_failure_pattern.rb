# frozen_string_literal: true

module Health
  # A diagnostic over current registered ordinary ResourceList refresh roots.
  # Job completion is not proof of populated or verified publisher inventory.
  # Never feed this observation into cycle admission, reconciliation or export.
  module DiscoveryFailurePattern
    CODE = "discovery_extraction_widespread_failure".freeze

    def self.for_cycles(cycles, as_of:)
      rows = Distillator::RefreshTask.where(cycle_id: cycles.map(&:id), job_class: "RefreshWebpageJob", created_at: ..as_of)
        .where("job_payload #>> '{arguments,1}' = 'resource_list'")
        .pluck(:cycle_id, Arel.sql("CASE WHEN jsonb_typeof(job_payload #> '{arguments,0}') = 'number' THEN job_payload #>> '{arguments,0}' END"), :status, :updated_at)
        .group_by(&:first)
      cycles.to_h do |cycle|
        entries = rows.fetch(cycle.id, [])
        groups = entries.group_by { |row| row[1] }
        # Duplicate or legacy ambiguous identity receipts must not manufacture
        # independent observations. Numeric IDs only; URL-only scope unknown.
        identified = groups.select { |key, _| key.to_s.match?(/\A[1-9]\d*\z/) }
        outcomes = identified.values.map do |group|
          statuses = group.map { |row| row[3] <= as_of ? row[2] : "unknown" }.uniq
          if statuses == ["completed_with_issues"]
            :extraction_failed
          elsif statuses == ["succeeded"]
            :completed
          else
            :unresolved
          end
        end
        failed = outcomes.count(:extraction_failed)
        completed = outcomes.count(:completed)
        total = identified.size
        scope_complete = cycle.queue_completed_at.present? && cycle.queue_completed_at <= as_of && entries.all? { |row| row[1].to_s.match?(/\A[1-9]\d*\z/) }
        all_failed = scope_complete && total.positive? && failed == total
        suspected = failed >= 2 && completed.zero? && !all_failed
        state = if cycle.status == "cancelled"
          "not_applicable"
        elsif all_failed
          "all_registered_lists_failed"
        elsif suspected
          "suspected_widespread_failure"
        elsif failed.positive?
          "partial_failure"
        else
          "unverified"
        end
        result = { state: state, basis: "registered_resource_list_refresh_task_outcomes", registered_lists: total,
          failed_lists: failed, completed_lists: completed, unresolved_lists: total - failed - completed,
          registered_scope_complete: scope_complete, publisher_inventory: "unverified", common_cause: "unverified" }
        if state.in?(%w[all_registered_lists_failed suspected_widespread_failure])
          summary = if all_failed
            "All #{total} registered ResourceList refresh pages reported extraction issues. Verify calendar structure and discovery; existing Event processing continues."
          else
            "#{failed} registered ResourceList pages reported extraction issues, with no successful root receipt yet. Possible shared calendar change; other work continues."
          end
          result[:issue] = { code: CODE, priority: 2, state: "danger", summary: summary,
            affected_count: failed, affected_unit: "ResourceList webpages", observed_at: entries.map { |row| row[3] }.select { |at| at <= as_of }.max }
        end
        [cycle.id, result]
      end
    end
  end
end
