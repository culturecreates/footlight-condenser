# frozen_string_literal: true

module Health
  # Read-only operational status. Historical progress is not a health score:
  # only recorded work and specific blocked prerequisites justify a next action.
  class HistoricalCleanup
    QUEUE_REVIEW_AFTER = 2.hours
    SUCCEEDED = %w[imported imported_with_issues].freeze

    def self.call(website:)
      return nil unless website.exclude_past_events? && ResourceLists::HistoricalBacklogSweep.supported?(website)

      runs = website.resource_list_refresh_runs
      latest = runs.order(id: :desc).first
      # Retain the receipt, but an earlier configuration's failure does not
      # block cleanup status for the currently selected ResourceLists.
      latest = nil if ResourceLists::DiscoveryConfiguration.obsolete_failed_attempt?(
        website: website, attempt: latest)
      completed = runs.where(status: SUCCEEDED).order(id: :desc).first
      details = completed&.details || {}
      progress = details["historical_backlog_progress"] || {}
      batch = details["historical_backlog"] || {}
      scheduled = website.schedule_every_days.to_i.positive? && website.schedule_time.present?
      excluded = Array(details["excluded_urls"]).size
      archived = progress.fetch("archived", batch.fetch("archived", 0)).to_i
      receipts = website.resource_list_exclusions.where(reason: "past_event").count

      state, headline, detail = if latest && !SUCCEEDED.include?(latest.status)
        if %w[running awaiting_dates].include?(latest.status)
          ["neutral", "Discovery is running", "No additional refresh is needed. The last successful inventory remains available."]
        else
          ["caution", "Inspect failed discovery", "A later discovery attempt failed. Review its error; do not repeat refreshes to advance historical cleanup."]
        end
      elsif !completed
        if scheduled
          ["neutral", "Awaiting initial verified discovery", "Historical exclusion will run after a successful scheduled Event discovery."]
        else
          ["caution", "A verified discovery is needed", "No successful capture or schedule is recorded. Run Event discovery once after verifying settings."]
        end
      elsif details.dig("snapshot", "configuration_digest") != ResourceLists::DiscoveryConfiguration.digest(website)
        ["caution", "Discovery settings changed", "Wait for the next scheduled discovery, or run one verified refresh if it is needed now."]
      elsif progress["status"] == "scheduled"
        next_at = Time.iso8601(progress["next_batch_at"]) if progress["next_batch_at"]
        if next_at && next_at < Time.current - QUEUE_REVIEW_AFTER
          ["caution", "Check historical sweep worker", "The scheduled follow-up is overdue. Inspect the queue; another XML refresh will not resolve this."]
        else
          ["good", "No action required", "Backlog checks continue automatically at a limited pace, without another XML refresh."]
        end
      elsif progress["status"] == "no_eligible"
        ["good", "No action required", "No additional eligible pages remain in this capture. Unverified pages are retained."]
      elsif progress["status"] == "batch_limit"
        if scheduled
          ["neutral", "Waiting for the next scheduled discovery", "The automatic per-capture safety limit was reached. Remaining eligible pages can be checked after the next verified capture."]
        else
          ["caution", "Automatic batch limit reached", "No schedule is configured. Review the remaining backlog before requesting another capture."]
        end
      elsif %w[enqueue_failed no_progress].include?(progress["status"])
        ["caution", "Inspect backlog processing", "The automatic follow-up could not advance. Check the worker/queue and recorded evidence; repeated XML refreshes are not the remedy."]
      elsif details["historical_backlog_queued_at"]
        queued_at = Time.iso8601(details["historical_backlog_queued_at"])
        if queued_at < Time.current - QUEUE_REVIEW_AFTER
          ["caution", "Check historical sweep worker", "The last imported inventory has a sweep queued without a completed receipt; inspect the job queue."]
        else
          ["neutral", "Historical sweep queued", "No additional refresh is needed while the automatic backlog job is pending."]
        end
      elsif scheduled
        ["neutral", "Waiting for automatic historical checks", "Historical cleanup follows successful scheduled Event discovery."]
      else
        ["caution", "No automatic refresh schedule", "Historical processing has no pending job or scheduled discovery. Inspect Event discovery settings."]
      end

      { state: state, headline: headline, detail: detail,
        excluded_from_latest_import: excluded, archived_since_import: archived,
        confirmed_receipts: receipts, remaining_eligible: progress.fetch("remaining_eligible", batch["remaining"]),
        last_success_at: completed&.completed_at }
    rescue StandardError => error
      Rails.logger.warn(event: "health.historical_cleanup_unavailable", website_id: website.id,
        error_class: error.class.name)
      { state: "caution", headline: "Inspect historical sweep evidence",
        detail: "Saved cleanup evidence could not be assessed; inspect the completed discovery receipt.",
        excluded_from_latest_import: 0, archived_since_import: 0, confirmed_receipts: 0,
        remaining_eligible: nil }
    end
  end
end
