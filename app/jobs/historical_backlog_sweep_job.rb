# frozen_string_literal: true

# Runs after a successful ResourceList import, not from a pairing review.
# Historical backlog failures do not turn a successful discovery/import into
# a failure. The sweep has its own bounded per-page evidence and retry policy.
class HistoricalBacklogSweepJob < ApplicationJob
  queue_as :default

  def perform(website_id, refresh_run_id)
    website = Website.find_by(id: website_id)
    return unless website&.exclude_past_events?

    run = website.resource_list_refresh_runs.find_by(id: refresh_run_id)
    return unless run && %w[imported imported_with_issues].include?(run.status)

    result = ResourceLists::HistoricalBacklogSweep.call(website: website, run: run)
    return unless result

    Rails.logger.info(event: "resource_lists.historical_backlog_sweep",
      website_id: website.id, refresh_run_id: run.id, examined: result.examined,
      archived: result.archived, unverified: result.unverified, failed: result.failed,
      remaining: result.remaining)
  end
end
