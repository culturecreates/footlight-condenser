require "set"
require "time"

module Health
  # Retained evidence from actual Statement processing, not a reconstruction
  # of all HTTP requests. A successful extraction may use preserved HTML.
  # Never treat a timestamp or absence of an open issue as current origin proof.
  class AcquisitionObservation
    def self.call(evidence:)
      new(evidence).call
    end

    def initialize(evidence)
      @evidence = evidence
    end

    def call
      report = { basis: "retained_statement_fetch_provenance", current_origin_health: "unverified",
        events: summarize(@evidence.pages.map(&:id), total_pages: @evidence.total_pages) }
      return report if @evidence.webpage

      lists = Distillator::TransitionEventInventory.list_pages(@evidence.website.id)
      report[:resource_lists] = summarize(lists.order(:id).limit(Evidence::MAX_PAGES).pluck(:id), total_pages: lists.count)
      report[:blocked_fetches] = blocked_fetches
      report
    end

    private

    def summarize(page_ids, total_pages:)
      # Project scalar fields only. Do not read large dependency lists, cached
      # values, HTML, or response payloads into the assessment.
      rows = Statement.joins(:webpage, :source).where(webpage_id: page_ids, selected_individual: true, manual: false)
        .where("sources.website_id = webpages.website_id").pluck(:webpage_id,
          Arel.sql("fetch_provenance #>> '{saved,primary,result}'"),
          Arel.sql("fetch_provenance #>> '{saved,primary,source_fetched_at}'"),
          Arel.sql("fetch_provenance #>> '{saved,primary,backend}'"),
          Arel.sql("fetch_provenance #>> '{attempt,recorded_at}'"),
          Arel.sql("fetch_provenance #>> '{attempt,result}'"))
      primary_pages, timestamp_pages, failed_pages = Set.new, Set.new, Set.new
      primary_count = timestamp_count = attempts = failures = failed_with_saved = 0
      oldest = newest = nil
      backends = Hash.new(0)
      rows.each do |page_id, saved_result, stamp, backend, attempt_at, attempt_result|
        saved_primary = saved_result.present?
        if saved_primary
          primary_count += 1
          primary_pages << page_id
          backends[backend.in?(%w[native legacy condenser wringer replay]) ? backend : "unknown"] += 1
          if saved_result == "ok" && (time = recorded_time(stamp))
            timestamp_count += 1
            timestamp_pages << page_id
            oldest = time if oldest.nil? || time < oldest
            newest = time if newest.nil? || time > newest
          end
        end
        next unless recorded_time(attempt_at)

        attempts += 1
        next unless attempt_result == "failed"

        failures += 1
        failed_pages << page_id
        failed_with_saved += 1 if saved_primary
      end
      { unit: "selected_nonmanual_statements", inspected_webpages: page_ids.size, scope_webpages: total_pages,
        complete_scope: page_ids.size == total_pages, selected_statements: rows.size,
        saved_primary_statements: primary_count, webpages_with_saved_primary: primary_pages.size,
        saved_reported_source_timestamp_statements: timestamp_count, webpages_with_reported_source_timestamp: timestamp_pages.size,
        oldest_reported_source_timestamp: oldest&.iso8601(6), newest_reported_source_timestamp: newest&.iso8601(6),
        saved_primary_backend_statement_counts: backends.to_h, latest_attempt_recorded_statements: attempts,
        latest_failed_extraction_statements: failures, webpages_with_failed_extraction_attempt: failed_pages.size,
        latest_failed_with_saved_primary_statements: failed_with_saved }
    end

    def recorded_time(value)
      return if value.blank?
      time = Time.iso8601(value)
      time if time <= @evidence.as_of + 1.second
    rescue ArgumentError, TypeError
      nil
    end

    def blocked_fetches
      # Monitoring owns the incident lifecycle. Its site key is a saved
      # seedurl, not a foreign key; deleted/moved sources remain historical.
      # Do not copy messages or infer a current serving backend from them.
      scope = MonitoringIssue.open_issues.where(seedurl: @evidence.website.seedurl, kind: "blocked_fetch")
        .where("last_seen_at <= ?", @evidence.as_of)
      { open_incidents: scope.count, distinct_recorded_urls: scope.where.not(url: [nil, ""]).distinct.count(:url),
        first_seen_at: scope.minimum(:first_seen_at)&.iso8601(6),
        last_seen_at: scope.maximum(:last_seen_at)&.iso8601(6),
        basis: "unresolved_monitored_fetch_incidents", current_serving_health: "unverified" }
    end
  end
end
