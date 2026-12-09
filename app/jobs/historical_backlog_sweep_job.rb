# frozen_string_literal: true

# A successful ResourceList import starts a bounded sweep. If more eligible
# stored pages remain, continue against the SAME verified capture at a
# conservative pace; never re-fetch XML merely to drain the backlog.
class HistoricalBacklogSweepJob < ApplicationJob
  queue_as :default

  MAX_BATCHES_PER_CAPTURE = 20
  CONTINUATION_DELAY = 1.hour

  def perform(website_id, refresh_run_id, batch = 1)
    return unless batch.is_a?(Integer) && batch.between?(1, MAX_BATCHES_PER_CAPTURE)

    website = Website.find_by(id: website_id)
    return unless website&.exclude_past_events? && ResourceLists::HistoricalBacklogSweep.supported?(website)

    run = website.resource_list_refresh_runs.find_by(id: refresh_run_id)
    return unless run && %w[imported imported_with_issues].include?(run.status)
    # A duplicate delivery of a completed batch must not schedule a second
    # chain. Freshness, configuration and the captured inventory are checked
    # again by the sweep before every batch.
    return if run.details.dig("historical_backlog_progress", "batch").to_i >= batch

    result = ResourceLists::HistoricalBacklogSweep.call(website: website, run: run)
    return unless result

    still_latest = website.resource_list_refresh_runs.order(id: :desc).pick(:id) == run.id
    progressed = result.examined + result.failed > 0
    next_at = nil
    continuation_enqueued = false
    if result.remaining.positive? && progressed && still_latest && batch < MAX_BATCHES_PER_CAPTURE
      begin
        next_at = Time.current + CONTINUATION_DELAY
        continuation_enqueued = !!self.class.set(wait: CONTINUATION_DELAY).perform_later(website.id, run.id, batch + 1)
      rescue StandardError => error
        Rails.logger.warn(event: "resource_lists.historical_backlog_continuation_failed",
          website_id: website.id, refresh_run_id: run.id, error_class: error.class.name)
      end
    end

    state = if result.remaining.zero?
      "no_eligible"
    elsif !still_latest
      "superseded"
    elsif !progressed
      "no_progress"
    elsif batch >= MAX_BATCHES_PER_CAPTURE
      "batch_limit"
    elsif continuation_enqueued
      "scheduled"
    else
      "enqueue_failed"
    end

    run.with_lock do
      previous = run.details.fetch("historical_backlog_progress", {})
      # Retryable jobs can be delivered twice; never double-count a completed
      # batch or overwrite a newer progress receipt.
      next if previous.fetch("batch", 0).to_i >= batch
      counters = { "examined" => result.examined, "archived" => result.archived,
        "unverified" => result.unverified, "failed" => result.failed }
      totals = counters.to_h { |name, value| [name, previous[name].to_i + value] }
      progress = totals.merge("batch" => batch, "status" => state,
        "remaining_eligible" => result.remaining,
        "next_batch_at" => (next_at.iso8601(6) if continuation_enqueued),
        "updated_at" => Time.current.iso8601(6))
      run.update!(details: run.details.merge("historical_backlog_progress" => progress))
    end

    Rails.logger.info(event: "resource_lists.historical_backlog_sweep",
      website_id: website.id, refresh_run_id: run.id, batch: batch, state: state,
      examined: result.examined, archived: result.archived, unverified: result.unverified,
      failed: result.failed, remaining: result.remaining)
  end
end
