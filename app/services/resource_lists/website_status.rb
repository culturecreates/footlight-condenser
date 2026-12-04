# frozen_string_literal: true

module ResourceLists
  # A read-only view of workflow receipts, not a second persisted status.
  # "Same configuration" never means the publisher's site is unchanged.
  class WebsiteStatus
    SUCCEEDED = %w[imported imported_with_issues].freeze

    attr_reader :latest_attempt, :last_success, :progress_run, :discovered_count,
      :acquired_count, :refreshed_count, :outstanding_count, :resolved_pairs,
      :pending_count, :held_count, :configuration_state

    def initialize(website)
      @website = website
      runs = website.resource_list_refresh_runs
      @latest_attempt = runs.order(id: :desc).first
      @last_success = runs.where(status: SUCCEEDED).order(id: :desc).first
      # An incomplete/failed capture can still have acquired and refreshed Events.
      @progress_run = if @latest_attempt&.details&.key?("acquired_webpage_ids")
        @latest_attempt
      else
        @last_success
      end

      snapshot = @progress_run&.details&.dig("snapshot")
      @discovered_count = Array(snapshot["candidates"]).size if snapshot.is_a?(Hash)
      ids = if @progress_run&.details&.key?("acquired_webpage_ids")
        Array(@progress_run.details["acquired_webpage_ids"]).filter_map { |id| Integer(id, exception: false) }.uniq
      end
      @acquired_count = ids&.size

      if ids
        records = website.webpages.event_pages.where(id: ids).pluck(:rdf_uri, :language,
          :resource_list_identity_pending, :resource_list_refresh_requested_at, :resource_list_refreshed_at)
        @refreshed_count = records.count { |row| row[3] && row[4] && row[4] >= row[3] }
        @outstanding_count = records.count { |row| row[3] && (!row[4] || row[4] < row[3]) }
        @resolved_pairs = records.reject { |row| row[2] }.group_by(&:first).values.count do |group|
          group.map { |row| row[1] }.uniq.sort == %w[en fr]
        end
      end
      @pending_count = website.webpages.event_pages.where(resource_list_identity_pending: true).count
      holds = @progress_run&.details&.dig("held_candidates")
      @held_count = holds.size if holds.is_a?(Hash)
      @configuration_state = check_configuration
    end

    def attempt_label
      return "Not run" unless latest_attempt
      return "Discovery needed" if superseded_failed_attempt?
      return "Running — not recently updated" if running_unconfirmed?
      { "running" => "Running", "awaiting_dates" => "Waiting for Event evidence",
        "imported" => "Completed", "imported_with_issues" => "Completed with holds",
        "failed" => "Failed" }.fetch(latest_attempt.status, "Unknown")
    end

    def attempt_history_label
      superseded_failed_attempt? ? "Failed (earlier configuration)" : attempt_label
    end

    def superseded_failed_attempt?
      return false unless latest_attempt&.status == "failed"
      return @superseded_failed_attempt if defined?(@superseded_failed_attempt)
      @superseded_failed_attempt = DiscoveryConfiguration.obsolete_failed_attempt?(
        website: @website, attempt: latest_attempt)
    end

    def attempt_tone
      return "review" if superseded_failed_attempt?
      return "review" unless latest_attempt
      return "review" if running_unconfirmed?
      { "running" => "running", "awaiting_dates" => "running",
        "imported" => "passed", "imported_with_issues" => "review",
        "failed" => "failed" }.fetch(latest_attempt.status, "review")
    end

    def running_unconfirmed?
      latest_attempt&.status == "running" && latest_attempt.updated_at < 30.minutes.ago
    end

    def previous_success_retained?
      last_success && latest_attempt && latest_attempt.id != last_success.id &&
        !SUCCEEDED.include?(latest_attempt.status)
    end

    private

    def check_configuration
      return :not_checked unless last_success
      recorded = last_success.details.dig("snapshot", "configuration_digest")
      return :unknown if recorded.blank?
      recorded == DiscoveryConfiguration.digest(@website) ? :same : :changed
    rescue StandardError => error
      Rails.logger.warn("[ResourceLists::WebsiteStatus] Configuration comparison unavailable: #{error.class}")
      :unknown
    end
  end
end
