# frozen_string_literal: true

require "time"
require "set"

module Health
  # Explicit offline acceptance audit, not another routine Health measurement.
  # Reconciles the existing predicates without changing Statement selection,
  # refresh, review, cache preservation or publication behavior.
  class StatementAudit
    def self.call(website:, as_of: Time.current, limit: Evidence::MAX_PAGES)
      new(Evidence.new(website: website, as_of: as_of, limit: limit)).call
    end

    def initialize(evidence)
      @evidence = evidence
    end

    def call
      rows = selected_rows
      acquisition = rows.select { |row| StatementCurrency.automatic?(own_source: row[:own_source], manual: row[:manual]) }
      operational = acquisition.select { |row| row[:source_selected] == true }
      affected = rows.select { |row| row[:failed_attempt] || row[:problem] || row[:predates_source_update] }
      { website_id: @evidence.website.id, seedurl: @evidence.website.seedurl,
        as_of: @evidence.as_of.iso8601(6), configuration_digest: @evidence.configuration_digest,
        inspected_webpages: @evidence.pages.size, scope_webpages: @evidence.total_pages,
        complete_scope: @evidence.complete_sample?, freshness_target_seconds: @evidence.target_seconds,
        statement_population_version: StatementCurrency::VERSION,
        populations: {
          all_selected: summarize(rows), freshness: summarize(acquisition),
          acquisition: summarize(acquisition), operational: summarize(operational),
          excluded_from_acquisition: summarize(rows - acquisition),
          excluded_from_operational: summarize(acquisition - operational)
        },
        selection_breakdown: rows.group_by { |row| row.values_at(:own_source, :manual, :source_selected) }.map do |(own, manual, selected), members|
          { own_source: own, manual: manual, source_selected: selected, counts: summarize(members) }
        end,
        lifecycle_breakdown: rows.group_by { |row| row[:cohort] }.transform_values { |members| summarize(members) },
        affected_sources: affected.group_by { |row| row[:source_id] }.sort_by(&:first).map do |source_id, members|
          all = rows.select { |row| row[:source_id] == source_id }
          first = members.first
          { source_id: source_id, property_id: first[:property_id], property: first[:property],
            source_language: first[:source_language], own_source: first[:own_source], source_selected: first[:source_selected],
            total_selected_statements: all.size, affected: summarize(members),
            breakdown: members.group_by { |row| row.values_at(:cohort, :page_language, :manual, :status, :attempt_state, :attempt_primary_result) }.map do |key, subset|
              { cohort: key[0], page_language: key[1], manual: key[2], status: key[3],
                attempt_state: key[4], attempt_primary_result: key[5], counts: summarize(subset) }
            end }
        end,
        current_with_unresolved_time: overlap,
        limitations: [
          "Selected individually is authoritative; Source defaults and manual flags partition the existing scopes.",
          "A recorded failed attempt is not necessarily a fetch failure or a current Statement problem.",
          "Retained nonblank cache is not proof of a usable value; no cache content is reported.",
          "Source.updated_at is not an executed DSL revision. Counts do not establish causes.",
          "Absent attempt evidence does not prove success; historical attempts may be incomplete."
        ] }
    end

    private

    def selected_rows
      pages = @evidence.pages.index_by(&:id)
      identity_by_page = {}
      @evidence.groups.each do |key, members|
        members.each { |page| identity_by_page[page.id] = key }
      end
      scope = Statement.joins(:source).where(webpage_id: pages.keys, selected_individual: true)
      raw = scope.order("statements.id").pluck(:id, :webpage_id, :source_id, :manual, :status, :cache_refreshed,
        "sources.website_id", "sources.selected", "sources.property_id", "sources.language", "sources.updated_at",
        Arel.sql("COALESCE(btrim(statements.cache::text) NOT IN ('', '[]', 'null', '\"\"'), false)"),
        Arel.sql("fetch_provenance #>> '{saved,primary,result}'"),
        Arel.sql("fetch_provenance #>> '{saved,primary,source_fetched_at}'"),
        Arel.sql("fetch_provenance #>> '{attempt,recorded_at}'"),
        Arel.sql("fetch_provenance #>> '{attempt,result}'"),
        Arel.sql("fetch_provenance #>> '{attempt,primary,result}'"))
      properties = Property.where(id: raw.map { |row| row[8] }.uniq).pluck(:id, :label).to_h
      raw.map do |id, page_id, source_id, manual, status, refreshed, owner, selected, property_id, source_language,
          updated, nonblank, saved_primary, stamp, attempt_at, attempt_result, attempt_primary|
        key = identity_by_page.fetch(page_id)
        attempt_recorded = recorded_time(attempt_at).present?
        { id: id, page_id: page_id, identity: key, cohort: cohort(key), page_language: pages.fetch(page_id).language,
          source_id: source_id, property_id: property_id, property: properties[property_id], source_language: source_language,
          own_source: owner == @evidence.website.id, source_selected: selected, manual: manual, status: status,
          problem: status == "problem", nonblank_cache: nonblank == true,
          saved_primary: saved_primary.present?,
          timestamped_primary: saved_primary == "ok" && recorded_time(stamp).present?,
          attempt_recorded: attempt_recorded,
          attempt_state: attempt_recorded ? (attempt_result.presence || "unknown_result") : "unrecorded_or_invalid_timestamp",
          attempt_primary_result: attempt_primary.presence,
          failed_attempt: attempt_recorded && attempt_result == "failed",
          predates_source_update: !!(refreshed && updated && updated > refreshed),
          comparable_source_update: !!(refreshed && updated),
          outside_age_target: @evidence.target_seconds && (refreshed.nil? || refreshed < @evidence.as_of - @evidence.target_seconds) }
      end
    end

    def cohort(key)
      return "pending_identity" if @evidence.pending.key?(key)
      return "current_with_unresolved_time" if @evidence.current.key?(key) && @evidence.unresolved.key?(key)
      return "current" if @evidence.current.key?(key)
      return "confirmed_historical" if @evidence.historical.key?(key)

      "unresolved_only"
    end

    def summarize(rows)
      failed = rows.select { |row| row[:failed_attempt] }
      problem = rows.select { |row| row[:problem] }
      changed = rows.select { |row| row[:predates_source_update] }
      { statements: rows.size, webpages: rows.map { |row| row[:page_id] }.uniq.size,
        identity_groups: rows.map { |row| row[:identity] }.uniq.size,
        sources: rows.map { |row| row[:source_id] }.uniq.size,
        status_counts: rows.group_by { |row| row[:status] }.transform_values(&:size),
        attempt_states: rows.group_by { |row| row[:attempt_state] }.transform_values(&:size),
        latest_attempt_recorded: rows.count { |row| row[:attempt_recorded] },
        saved_primary: rows.count { |row| row[:saved_primary] },
        timestamped_primary: rows.count { |row| row[:timestamped_primary] },
        failed_attempts: failed.size, failed_with_saved_primary: failed.count { |row| row[:saved_primary] },
        failed_with_nonblank_cache: failed.count { |row| row[:nonblank_cache] },
        failed_with_problem_status: failed.count { |row| row[:problem] },
        failed_webpages: failed.map { |row| row[:page_id] }.uniq.size,
        failed_identity_groups: failed.map { |row| row[:identity] }.uniq.size,
        problem_status: problem.size, problem_without_recorded_failed_attempt: problem.count { |row| !row[:failed_attempt] },
        problem_identity_groups: problem.map { |row| row[:identity] }.uniq.size,
        predates_source_update: changed.size, changed_sources: changed.map { |row| row[:source_id] }.uniq.size,
        changed_identity_groups: changed.map { |row| row[:identity] }.uniq.size,
        comparable_source_update: rows.count { |row| row[:comparable_source_update] },
        outside_age_target: @evidence.target_seconds ? rows.count { |row| row[:outside_age_target] } : nil }
    end

    def recorded_time(value)
      return if value.blank?

      time = Time.iso8601(value)
      time if time <= @evidence.as_of + 1.second
    rescue ArgumentError, TypeError
      nil
    end

    def overlap
      keys = (@evidence.current.keys & @evidence.unresolved.keys) - @evidence.pending.keys
      listed = @evidence.inventory
      keys.map do |key|
        members = @evidence.groups.fetch(key)
        { webpage_ids: members.map(&:id), independently_saved_dates: @evidence.selected_dates(members),
          in_comparable_verified_inventory: !!(listed && listed[:comparable] && listed[:source_verified] &&
            members.any? { |page| listed[:urls].include?(page.url) }) }
      end
    end
  end
end
