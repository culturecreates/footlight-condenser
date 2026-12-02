# frozen_string_literal: true

module ResourceLists
  # Read-only view of the existing coordinated refresh receipt and Event
  # extraction timestamps. The pairing report is not a second job scheduler.
  class PairingWorkflowStatus
    attr_reader :website, :summary

    def initialize(website)
      @website = website
      @summary = WebsiteStatus.new(website)
    end

    def latest_run = summary.latest_attempt
    def last_success = summary.last_success
    def status = latest_run&.status || "not_run"
    def discovered = summary.discovered_count
    def acquired = summary.acquired_count
    def refreshed = summary.refreshed_count
    def outstanding = summary.outstanding_count
    def paired = summary.resolved_pairs
    def pending = summary.pending_count
    def held = summary.held_count
    def warning_count = (last_success&.details&.fetch("pairing_warnings", {}) || {}).size

    def stale?
      latest_run && latest_run.updated_at < 30.minutes.ago &&
        (status.in?(%w[queued running awaiting_dates]) || outstanding.to_i.positive?)
    end

    def finished?
      return true unless latest_run
      return true if status == "failed"
      return true if stale?
      !status.in?(%w[queued running awaiting_dates]) && outstanding.to_i.zero?
    end

    def label
      return "Needs operator attention — check job queue" if stale?
      return "Waiting for a worker" if status == "queued"
      return "Discovery and reconciliation running" if status == "running"
      return "Waiting for Event Dates evidence" if status == "awaiting_dates"
      return "Event extraction continuing" if outstanding.to_i.positive?
      return "Completed with holds" if status == "imported_with_issues"
      return "Completed" if status == "imported"
      return "Failed" if status == "failed"
      "Not run"
    end

    def tone
      return "failed" if status == "failed"
      return "review" if stale? || status == "imported_with_issues"
      return "running" unless finished?
      status == "imported" ? "passed" : "review"
    end
  end
end
