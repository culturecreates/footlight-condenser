module Health
  # Bounded chronological projection of retained receipts. Not an append-only
  # event stream: a mutable receipt exposes its latest recorded state only.
  # Do not run assessments, load payload blobs, or create history on reads.
  class OperationJournal
    DEFAULT_LIMIT = 50
    MAX_LIMIT = 100

    def self.call(website:, limit: DEFAULT_LIMIT, filters: {}, window: nil)
      raise ArgumentError, "Invalid journal limit" unless limit.is_a?(Integer) && limit.between?(1, MAX_LIMIT)

      new(website, limit, JournalFilters.new(filters), window).call
    end

    def initialize(website, limit, filters, window = nil)
      @website, @limit, @filters, @window = website, limit, filters, window
    end

    def call
      @matching_counts = {}
      rows = @filters.valid? ? discovery + refresh_cycles + lifecycle + transitions + diagnostics + rollout + incidents + delivery + baseline + source_checkpoints : []
      sorted = rows.sort_by { |row| @filters.sort_key(row) }
      sorted.reverse! if @filters.descending?
      page = sorted.first(@limit)
      more = sorted.size > @limit
      { basis: "retained_operation_receipts", complete_history: false, truncated: more,
        limit: @limit, filters: @filters.values, filter_errors: @filters.errors,
        matching_count: @matching_counts.values.sum, matching_counts: @matching_counts,
        next_before: more ? @filters.cursor_for(page.last) : nil,
        entries: page.map { |row| row.merge(at: row.fetch(:at).iso8601(6)) } }
    end

    private

    # Filter and order each source before its limit; merge using the same
    # deterministic order. Only internal expressions enter SQL; values bind.
    def recent(scope, clock, *columns, category:, state_column: "status", fixed_state: nil)
      return [] unless @filters.category?(category)

      if (configuration = @filters.values[:configuration])
        kind, digest = configuration.split(":")
        spec = configuration_spec(category)
        return [] unless spec && spec.first == kind
        scope = scope.where("(#{spec.last}) = ?", digest)
      end

      if (states = @filters.statuses)
        if fixed_state
          return [] unless states.include?(fixed_state)
        else
          scope = scope.where("(#{state_column}) IN (?)", states)
        end
      end
      # Window comes only from a site-scoped successful callback lookup.
      # Equal timestamps are kept together, not assigned an invented order
      # across different receipt tables.
      scope = scope.where("#{clock} > ?", @window[:after]) if @window&.dig(:after)
      scope = scope.where("#{clock} <= ?", @window[:through]) if @window&.dig(:through)
      scope = scope.where("#{clock} >= ?", @filters.from_time) if @filters.from_time
      scope = scope.where("#{clock} < ?", @filters.until_time) if @filters.until_time
      # Count non-null receipt primary keys before cursor or limit. Keep
      # the scalar projection explicit, including for diagnostic payload tables.
      @matching_counts[category] = scope.count(:id)
      status_sort = @filters.sort == "status" && !fixed_state
      status_expr = "(#{state_column}) COLLATE \"C\""
      if (cursor = @filters.cursor)
        primary, stamp, type, id = cursor
        constant = @filters.sort == "category" ? category : (@filters.sort == "status" ? fixed_state : nil)
        comparison = constant && (constant <=> primary)
        if comparison && comparison != 0
          return [] unless @filters.descending? ? comparison.negative? : comparison.positive?
        else
          op = @filters.descending? ? "<" : ">"
          type_comparison = JournalFilters::TYPES.fetch(category) <=> type
          inclusive = @filters.descending? ? type_comparison.negative? : type_comparison.positive?
          tail_sql, tail_args = if type_comparison.zero?
            ["(#{clock} #{op} ? OR (#{clock} = ? AND id #{op} ?))", [stamp, stamp, id]]
          else
            ["#{clock} #{op}#{'=' if inclusive} ?", [stamp]]
          end
          scope = if status_sort
            scope.where("(#{status_expr} #{op} ?) OR (#{status_expr} = ? AND (#{tail_sql}))", primary, primary, *tail_args)
          else
            scope.where(tail_sql, *tail_args)
          end
        end
      end
      direction = @filters.direction.upcase
      order = [("#{status_expr} #{direction}" if status_sort), "#{clock} #{direction}", "id #{direction}"].compact.join(", ")
      scope.order(Arel.sql(order)).limit(@limit + 1).pluck(:id, Arel.sql(clock), *columns)
    end

    def entry(type, id, at, category, status, timestamp_basis, details = {})
      { receipt_type: type, receipt_id: id, at: at, category: category, status: status,
        timestamp_basis: timestamp_basis, details: details }
    end

    def array_count(key)
      Arel.sql("CASE WHEN jsonb_typeof(details -> '#{key}') = 'array' THEN jsonb_array_length(details -> '#{key}') END")
    end

    # These identifiers describe different input scopes. Never compare them
    # as though they were a single Source revision or proof of execution.
    def configuration_spec(category)
      case category
      when "discovery" then ["discovery_configuration", "details #>> '{snapshot,configuration_digest}'"]
      when "saved_diagnostic", "baseline" then ["discovery_configuration", "configuration_digest"]
      when "lifecycle" then ["lifecycle_configuration", "configuration_digest"]
      when "transition_diagnostic" then ["transition_scope", "configuration_digest"]
      when "source_checkpoint" then ["owned_source_settings", "configuration_digest"]
      end
    end

    def configuration_reference(category, digest)
      return unless digest.to_s.match?(/\A[0-9a-f]{64}\z/)

      { kind: configuration_spec(category).first, digest: digest }
    end

    def discovery
      candidate_count = Arel.sql("CASE WHEN jsonb_typeof(details #> '{snapshot,candidates}') = 'array' THEN jsonb_array_length(details #> '{snapshot,candidates}') END")
      prepared_count = Arel.sql("CASE WHEN jsonb_typeof(details #> '{snapshot,prepared_source_manifest,entries}') = 'array' THEN jsonb_array_length(details #> '{snapshot,prepared_source_manifest,entries}') END")
      recent(@website.resource_list_refresh_runs, "updated_at", :status, array_count("created_webpage_ids"),
        array_count("acquired_webpage_ids"), array_count("excluded_urls"),
        Arel.sql(configuration_spec("discovery").last), Arel.sql("details #>> '{snapshot,status}'"),
        candidate_count, prepared_count, Arel.sql("details #>> '{snapshot,prepared_source_manifest,digest}'"),
        category: "discovery").map do |id, at, status, created, acquired, excluded, digest, capture_state, candidates, prepared, prepared_digest|
        entry("ResourceListRefreshRun", id, at, "discovery", status, "receipt_updated_at",
          { capture_state: capture_state.presence_in(%w[complete_capture no_event_discovery incomplete]),
            captured_candidate_entries: candidates, created_page_entries: created, acquired_page_entries: acquired,
            excluded_url_entries: excluded, prepared_source_entries: prepared })
          .merge(configuration: configuration_reference("discovery", digest),
            prepared_source_manifest_digest: prepared_digest.to_s.match?(/\A[0-9a-f]{64}\z/) ? prepared_digest : nil)
      end
    end

    def refresh_cycles
      recent(@website.refresh_cycles, "updated_at", :status, category: "refresh").map do |id, at, status|
        entry("Distillator::RefreshCycle", id, at, "refresh", status, "receipt_updated_at")
      end
    end

    def lifecycle
      recent(@website.event_lifecycle_runs, "updated_at", :status, :kind, :mode, :configuration_digest, category: "lifecycle").map do |id, at, status, kind, mode, digest|
        entry("EventLifecycleRun", id, at, "lifecycle", status, "receipt_updated_at", { kind: kind, mode: mode })
          .merge(configuration: configuration_reference("lifecycle", digest))
      end
    end

    def transitions
      recent(@website.transition_runs, "updated_at", :status,
        Arel.sql("check_options ->> 'include_retired'"), :configuration_digest, category: "transition_diagnostic").map do |id, at, status, retired, digest|
        entry("Distillator::TransitionRun", id, at, "transition_diagnostic", status, "receipt_updated_at",
          { historical_audit: retired == "true" }).merge(configuration: configuration_reference("transition_diagnostic", digest))
      end
    end

    def diagnostics
      recent(HealthDiagnosticRun.for_scope(@website), "updated_at", :status, :configuration_digest, category: "saved_diagnostic").map do |id, at, status, digest|
        entry("HealthDiagnosticRun", id, at, "saved_diagnostic", status, "receipt_updated_at")
          .merge(configuration: configuration_reference("saved_diagnostic", digest))
      end
    end

    def rollout
      recent(@website.rollout_events, "created_at", :from_mode, :to_mode, category: "rollout", fixed_state: "recorded").map do |id, at, from, to|
        entry("Distillator::RolloutEvent", id, at, "rollout", "recorded", "recorded_at",
          { from_mode: from, to_mode: to })
      end
    end

    def incidents
      scope = MonitoringIssue.where(seedurl: @website.seedurl)
      recent(scope, "GREATEST(last_seen_at, resolved_at)", :kind, :occurrences, :first_seen_at, :last_seen_at, :resolved_at,
        category: "incident", state_column: "CASE WHEN resolved_at IS NULL THEN 'open' ELSE 'resolved' END")
        .map do |id, at, kind, occurrences, first, last, resolved|
        entry("MonitoringIssue", id, at, "incident", resolved ? "resolved" : "open", "last_observation_or_resolution",
          { kind: kind, occurrences: occurrences, first_seen_at: first.iso8601(6),
            last_seen_at: last.iso8601(6), resolved_at: resolved&.iso8601(6) })
      end
    end

    def delivery
      return [] if @website.test_copy_of_website_id.present? || @website.seedurl.blank?

      # All retained artifact Messages participate in the same chronological
      # receipt population. Classify only bounded page candidates; never put
      # raw webhook payloads in the returned journal or logs.
      scope = Message.where(artifact: @website.seedurl)
      recent(scope, "created_at", :message, category: "delivery", fixed_state: "recorded").map do |id, at, body|
        evidence = ArtsdataMessage.classify(body)
        details = { stage: evidence[:stage], outcome: evidence[:outcome], http_code: evidence[:http_code],
          reported_violations: evidence[:violations], reported_invalid_triples: evidence[:reported_triples] }
        # Preserve legacy raw-receipt consumers and interval-boundary semantics.
        if evidence[:stage] == "import_callback"
          details[:import_outcome] = evidence[:outcome] == "passed" ? "passed" : "failed"
        end
        entry("Message", id, at, "delivery", "recorded", "recorded_at", details.compact)
      end
    end

    def source_checkpoints
      changed_count = Arel.sql("payload ->> 'changed_source_count'")
      counts = %w[added_source_ids removed_source_ids].map do |key|
        Arel.sql("CASE WHEN jsonb_typeof(payload -> '#{key}') = 'array' THEN jsonb_array_length(payload -> '#{key}') END")
      end
      recent(HealthSourceCheckpoint.where(website_id: @website.id), "captured_at", :configuration_digest,
        *counts, changed_count, Arel.sql("payload ->> 'previous_comparable'"), category: "source_checkpoint",
        fixed_state: "recorded").map do |id, at, digest, added, removed, changed, comparable|
        entry("HealthSourceCheckpoint", id, at, "source_checkpoint", "recorded", "capture_completed_at",
          { reference: comparable == "true" ? "net changes" : "initial or new definition",
            added_sources: added, removed_sources: removed, changed_sources: changed && changed.to_i })
          .merge(configuration: configuration_reference("source_checkpoint", digest))
      end
    end

    def baseline
      recent(HealthBaseline.where(website_id: @website.id), "completed_at", :captured_at, :configuration_digest, category: "baseline", fixed_state: "initial_observed").map do |id, at, captured, digest|
        entry("HealthBaseline", id, at, "baseline", "initial_observed", "capture_completed_at",
          { captured_at: captured.iso8601(6), verified_healthy: false }).merge(configuration: configuration_reference("baseline", digest))
      end
    end
  end
end
