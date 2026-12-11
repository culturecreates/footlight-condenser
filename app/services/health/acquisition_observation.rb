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

      lists = self.class.resource_lists(@evidence.website)
      report[:resource_lists] = summarize(lists.order(:id).limit(Evidence::MAX_PAGES).pluck(:id), total_pages: lists.count)
      report[:blocked_fetches] = blocked_fetches
      report
    end

    def self.resource_lists(website)
      Distillator::TransitionEventInventory.list_pages(website.id)
    end

    # Same projection and timestamp qualification as the aggregate observation.
    def failed_attempt_rows(page_ids)
      projected_rows(page_ids).filter_map do |row|
        failed_attempt(row, recorded_time(row[6]))
      end
    end

    private

    def projected_rows(page_ids)
      # Project scalar fields only. Do not read large dependency lists, cached
      # values, HTML, or response payloads into the assessment.
      Statement.joins(:webpage, :source).where(webpage_id: page_ids, selected_individual: true, manual: false)
        .where("sources.website_id = webpages.website_id").pluck(:webpage_id,
          Arel.sql("fetch_provenance #>> '{saved,primary,result}'"),
          Arel.sql("fetch_provenance #>> '{saved,primary,source_fetched_at}'"),
          Arel.sql("fetch_provenance #>> '{saved,primary,backend}'"),
          Arel.sql("fetch_provenance #>> '{saved,primary,source_timestamp_basis}'"),
          Arel.sql("fetch_provenance #>> '{saved,primary,wringer_reported_origin_success_at}'"),
          Arel.sql("fetch_provenance #>> '{attempt,recorded_at}'"),
          Arel.sql("fetch_provenance #>> '{attempt,result}'"),
          Arel.sql("fetch_provenance #>> '{attempt,primary,result}'"), :source_id, :status, :id)
    end

    def failed_attempt(row, time)
      return unless time && row[7] == "failed"

      { webpage_id: row[0], source_id: row[9], statement_id: row[11], primary_result: row[8],
        saved_primary: row[1].present?, problem_status: row[10] == "problem", status: row[10],
        attempted_at: time.iso8601(6) }
    end

    def summarize(page_ids, total_pages:)
      rows = projected_rows(page_ids)
      primary_pages, timestamp_pages, failed_pages = Set.new, Set.new, Set.new
      primary_count = timestamp_count = attempts = failures = failed_with_saved = 0
      oldest = newest = oldest_wringer = newest_wringer = nil
      wringer_count = 0
      wringer_pages = Set.new
      backends = Hash.new(0)
      timestamp_bases = Hash.new(0)
      failed_rows = []
      rows.each do |row|
        page_id, saved_result, stamp, backend, basis, wringer_stamp, attempt_at = row
        saved_primary = saved_result.present?
        if saved_primary
          primary_count += 1
          primary_pages << page_id
          backends[backend.in?(%w[native legacy condenser wringer replay phantomjs api]) ? backend : "unknown"] += 1
          if saved_result == "ok" && (time = recorded_time(stamp))
            timestamp_count += 1
            timestamp_pages << page_id
            timestamp_bases[basis.in?(%w[distillator_cache_success api_response_received]) ? basis : "unknown"] += 1
            if backend == "legacy" && basis == "distillator_cache_success" &&
                (upstream = recorded_time(wringer_stamp)) && upstream <= time + 1.second
              wringer_count += 1
              wringer_pages << page_id
              oldest_wringer = upstream if oldest_wringer.nil? || upstream < oldest_wringer
              newest_wringer = upstream if newest_wringer.nil? || upstream > newest_wringer
            end
            oldest = time if oldest.nil? || time < oldest
            newest = time if newest.nil? || time > newest
          end
        end
        next unless (attempt_time = recorded_time(attempt_at))

        attempts += 1
        next unless (failure = failed_attempt(row, attempt_time))

        failures += 1
        failed_pages << page_id
        failed_with_saved += 1 if saved_primary
        failed_rows << failure
      end
      { unit: "selected_nonmanual_statements", inspected_webpages: page_ids.size, scope_webpages: total_pages,
        complete_scope: page_ids.size == total_pages, selected_statements: rows.size,
        saved_primary_statements: primary_count, webpages_with_saved_primary: primary_pages.size,
        saved_reported_source_timestamp_statements: timestamp_count, webpages_with_reported_source_timestamp: timestamp_pages.size,
        oldest_reported_source_timestamp: oldest&.iso8601(6), newest_reported_source_timestamp: newest&.iso8601(6),
        reported_timestamp_basis_counts: timestamp_bases.to_h,
        wringer_reported_origin_success_statements: wringer_count, webpages_with_wringer_reported_origin_success: wringer_pages.size,
        oldest_wringer_reported_origin_success: oldest_wringer&.iso8601(6),
        newest_wringer_reported_origin_success: newest_wringer&.iso8601(6),
        saved_primary_backend_statement_counts: backends.to_h, latest_attempt_recorded_statements: attempts,
        latest_failed_extraction_statements: failures, webpages_with_failed_extraction_attempt: failed_pages.size,
        latest_failed_with_saved_primary_statements: failed_with_saved,
        failed_attempt_breakdown: AttemptBreakdown.call(rows: failed_rows, evidence: @evidence) }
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
