module Health
  # Bounded chronological projection of retained receipts. Not an append-only
  # event stream: a mutable receipt exposes its latest recorded state only.
  # Do not run assessments, load payload blobs, or create history on reads.
  class OperationJournal
    DEFAULT_LIMIT = 50
    MAX_LIMIT = 100

    def self.call(website:, limit: DEFAULT_LIMIT)
      raise ArgumentError, "Invalid journal limit" unless limit.is_a?(Integer) && limit.between?(1, MAX_LIMIT)

      new(website, limit).call
    end

    def initialize(website, limit)
      @website, @limit = website, limit
    end

    def call
      rows = discovery + refresh_cycles + lifecycle + transitions + diagnostics + rollout + incidents + delivery + baseline
      sorted = rows.sort_by { |row| [row.fetch(:at), row.fetch(:receipt_type), row.fetch(:receipt_id)] }.reverse
      { basis: "retained_operation_receipts", complete_history: false, truncated: sorted.size > @limit,
        limit: @limit, entries: sorted.first(@limit).map { |row| row.merge(at: row.fetch(:at).iso8601(6)) } }
    end

    private

    def recent(scope, clock, *columns)
      scope.order(Arel.sql("#{clock} DESC, id DESC")).limit(@limit + 1)
        .pluck(:id, Arel.sql(clock), *columns)
    end

    def entry(type, id, at, category, status, timestamp_basis, details = {})
      { receipt_type: type, receipt_id: id, at: at, category: category, status: status,
        timestamp_basis: timestamp_basis, details: details }
    end

    def array_count(key)
      Arel.sql("CASE WHEN jsonb_typeof(details -> '#{key}') = 'array' THEN jsonb_array_length(details -> '#{key}') END")
    end

    def discovery
      recent(@website.resource_list_refresh_runs, "updated_at", :status, array_count("created_webpage_ids"),
        array_count("acquired_webpage_ids"), array_count("excluded_urls")).map do |id, at, status, created, acquired, excluded|
        entry("ResourceListRefreshRun", id, at, "discovery", status, "receipt_updated_at",
          { created_page_entries: created, acquired_page_entries: acquired, excluded_url_entries: excluded })
      end
    end

    def refresh_cycles
      recent(@website.refresh_cycles, "updated_at", :status).map do |id, at, status|
        entry("Distillator::RefreshCycle", id, at, "refresh", status, "receipt_updated_at")
      end
    end

    def lifecycle
      recent(@website.event_lifecycle_runs, "updated_at", :status, :kind, :mode).map do |id, at, status, kind, mode|
        entry("EventLifecycleRun", id, at, "lifecycle", status, "receipt_updated_at", { kind: kind, mode: mode })
      end
    end

    def transitions
      recent(@website.transition_runs, "updated_at", :status,
        Arel.sql("check_options ->> 'include_retired'")).map do |id, at, status, retired|
        entry("Distillator::TransitionRun", id, at, "transition_diagnostic", status, "receipt_updated_at",
          { historical_audit: retired == "true" })
      end
    end

    def diagnostics
      recent(HealthDiagnosticRun.for_scope(@website), "updated_at", :status).map do |id, at, status|
        entry("HealthDiagnosticRun", id, at, "saved_diagnostic", status, "receipt_updated_at")
      end
    end

    def rollout
      recent(@website.rollout_events, "created_at", :from_mode, :to_mode).map do |id, at, from, to|
        entry("Distillator::RolloutEvent", id, at, "rollout", "recorded", "recorded_at",
          { from_mode: from, to_mode: to })
      end
    end

    def incidents
      scope = MonitoringIssue.where(seedurl: @website.seedurl)
      recent(scope, "GREATEST(last_seen_at, resolved_at)", :kind, :occurrences, :first_seen_at, :last_seen_at, :resolved_at)
        .map do |id, at, kind, occurrences, first, last, resolved|
        entry("MonitoringIssue", id, at, "incident", resolved ? "resolved" : "open", "last_observation_or_resolution",
          { kind: kind, occurrences: occurrences, first_seen_at: first.iso8601(6),
            last_seen_at: last.iso8601(6), resolved_at: resolved&.iso8601(6) })
      end
    end

    def delivery
      return [] if @website.test_copy_of_website_id.present?

      # Record callback categories only. Do not reproduce Artsdata outcome
      # parsing or attach messages to an unproven export cohort.
      kind = <<~SQL.squish
        CASE
          WHEN message LIKE 'DataID created:%' THEN 'dataset_registration'
          WHEN message ILIKE 'Passed SHACL%' OR message ILIKE 'Failed SHACL%' THEN 'shacl_callback'
          WHEN message ILIKE 'Artsdata import result:%' THEN 'import_callback'
          WHEN message ILIKE 'Artsdata post import SPARQLs result:%' THEN 'post_import_callback'
        END
      SQL
      scope = Message.where(artifact: @website.seedurl).where("(#{kind}) IS NOT NULL")
      recent(scope, "created_at", Arel.sql(kind)).map do |id, at, stage|
        entry("Message", id, at, "delivery", "recorded", "recorded_at", { stage: stage })
      end
    end

    def baseline
      recent(HealthBaseline.where(website_id: @website.id), "completed_at", :captured_at).map do |id, at, captured|
        entry("HealthBaseline", id, at, "baseline", "initial_observed", "capture_completed_at",
          { captured_at: captured.iso8601(6), verified_healthy: false })
      end
    end
  end
end
