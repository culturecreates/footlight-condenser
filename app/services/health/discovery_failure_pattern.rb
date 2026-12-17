# frozen_string_literal: true

require "uri"

module Health
  # Ordinary registered ResourceList roots, not verified publisher inventory.
  # Group by current stored URL, owner, target, language and effective selected
  # discovery Source membership. Current membership is not execution lineage.
  # Never feed this diagnostic into processing or publication admission.
  module DiscoveryFailurePattern
    CODE = "discovery_extraction_widespread_failure".freeze
    PATH_PAGE = %r{\A(.*?)/(page/|Page-)(\d+)/?\z}i
    LABELS = ["URI List", "Webpage URL List"].freeze

    def self.for_cycles(cycles, as_of:)
      cycles = cycles.to_a
      rows = Distillator::RefreshTask.where(cycle_id: cycles.map(&:id), job_class: "RefreshWebpageJob", created_at: ..as_of)
        .where("job_payload #>> '{arguments,1}' = 'resource_list'")
        .pluck(:cycle_id, Arel.sql("CASE WHEN jsonb_typeof(job_payload #> '{arguments,0}') = 'number' THEN job_payload #>> '{arguments,0}' END"), :status, :updated_at)
        .group_by(&:first)
      ids = rows.values.flatten(1).filter_map { |row| row[1].to_i if row[1].to_s.match?(/\A[1-9]\d*\z/) }.uniq
      pages = Distillator::TransitionEventInventory.list_pages(cycles.map(&:website_id)).where(id: ids).index_by(&:id)
      sources = Statement.joins(:webpage, source: :property).where(webpage_id: pages.keys, selected_individual: true, manual: false)
        .where(properties: { label: LABELS }).where("sources.website_id = webpages.website_id")
        .distinct.pluck(:webpage_id, :source_id, "properties.label").group_by(&:first)
      cycles.to_h do |cycle|
        entries = rows.fetch(cycle.id, [])
        groups = entries.group_by { |row| row[1] }
        identified = groups.select { |key, _| key.to_s.match?(/\A[1-9]\d*\z/) }
        outcomes = identified.map do |key, group|
          statuses = group.map { |row| row[3] <= as_of ? row[2] : "unknown" }.uniq
          state = if statuses == ["completed_with_issues"]
            :extraction_failed
          elsif statuses == ["succeeded"]
            :completed
          else
            :unresolved
          end
          page = pages[key.to_i]
          page = nil unless page && (page.discovery_target_website_id || page.website_id) == cycle.website_id && page.updated_at <= as_of
          membership = sources.fetch(key.to_i, []).map { |row| row.drop(1) }.sort
          { id: key.to_i, state: state, page: page, membership: membership,
            at: group.map { |row| row[3] }.select { |at| at <= as_of }.max }
        end
        failed = outcomes.count { |row| row[:state] == :extraction_failed }
        completed = outcomes.count { |row| row[:state] == :completed }
        total = outcomes.size
        scope_complete = cycle.queue_completed_at.present? && cycle.queue_completed_at <= as_of && entries.all? { |row| row[1].to_s.match?(/\A[1-9]\d*\z/) }
        all_failed = scope_complete && total.positive? && failed == total
        families = family_patterns(outcomes, scope_complete: scope_complete)
        severe = families.select { |family| family[:priority] == 1 }
        attention = families.select { |family| family[:priority] == 2 }
        suspected = failed >= 2 && completed.zero? && !all_failed
        state = if cycle.status == "cancelled"
          "not_applicable"
        elsif all_failed
          "all_registered_lists_failed"
        elsif severe.any?
          severe.any? { |family| family[:state] == "suspected_pagination_change" } ? "suspected_pagination_change" : "suspected_widespread_failure"
        elsif suspected
          "suspected_widespread_failure"
        elsif attention.any?
          "pagination_coverage_attention"
        elsif failed.positive?
          "partial_failure"
        elsif scope_complete && total.positive? && completed == total
          "all_registered_roots_completed"
        else
          "unverified"
        end
        result = { state: state, basis: "registered_resource_list_refresh_task_outcomes", registered_lists: total,
          failed_lists: failed, completed_lists: completed, unresolved_lists: total - failed - completed,
          registered_scope_complete: scope_complete, publisher_inventory: "unverified", common_cause: "unverified",
          family_basis: "current_stored_url_language_and_selected_source_membership", execution_lineage: "unverified",
          families: families, root_outcomes: outcomes.map { |row| { webpage_id: row[:id], state: row[:state].to_s, observed_at: row[:at] } } }
        if state.in?(%w[all_registered_lists_failed suspected_widespread_failure suspected_pagination_change pagination_coverage_attention])
          priority = state == "pagination_coverage_attention" ? 2 : 1
          affected = if all_failed || (suspected && severe.empty?)
            outcomes.select { |row| row[:state] == :extraction_failed }.pluck(:id)
          else
            (priority == 1 ? severe : attention).flat_map { |family| family[:failed_webpage_ids] }.uniq
          end
          summary = case state
          when "all_registered_lists_failed"
            "All #{total} registered ResourceList refresh pages reported extraction issues. Verify calendar structure; existing Event processing continues."
          when "suspected_pagination_change"
            "First page completed but subsequent pages failed in a pagination family. Verify pagination and coverage; unrelated processing continues."
          when "pagination_coverage_attention"
            "ResourceList extraction issues interrupt a pagination sequence. Review page-specific extraction and coverage; unrelated processing continues."
          else
            "Repeated ResourceList extraction issues with no successful root in the affected scope. Possible shared calendar change; unrelated processing continues."
          end
          result[:issue] = { code: CODE, priority: priority, state: priority == 1 ? "danger" : "caution", summary: summary,
            affected_count: affected.size, affected_unit: "ResourceList webpages",
            observed_at: outcomes.select { |row| affected.include?(row[:id]) }.filter_map { |row| row[:at] }.max }
        end
        [cycle.id, result]
      end
    end

    def self.family_patterns(outcomes, scope_complete:)
      entries = outcomes.filter_map do |row|
        next unless row[:membership].any? { |_, label| label == "Webpage URL List" }
        signature = row[:page] && signature_for(row[:page], row[:membership])
        [signature, row] if signature
      end
      entries.group_by { |signature, _| signature.first }.values.filter_map do |group|
        next unless group.size > 1 && group.any? { |signature, _| signature[2] }
        next unless group.filter_map { |signature, _| signature[3] }.uniq.one?
        implicit = group.count { |signature, _| !signature[2] }
        explicit = group.filter_map { |signature, _| signature[1] if signature[2] }
        # An unnumbered URL is page 1 only when explicit pages begin at 2.
        # Never infer equivalence if a numbered first page also exists.
        next if implicit > 1 || (implicit == 1 && explicit.min != 2)
        ordered = group.map { |signature, row| [signature[2] ? signature[1] : 1, row] }.sort_by(&:first)
        numbers = ordered.map(&:first)
        next unless numbers.uniq.size == numbers.size
        contiguous = numbers.first.in?([0, 1]) && numbers.each_cons(2).all? { |a, b| b == a + 1 }
        states = ordered.map { |_, row| row[:state] }
        failures = states.count(:extraction_failed)
        successes = states.count(:completed)
        pending = states.count(:unresolved)
        first_success = contiguous && states.first == :completed
        later_failure = first_success && states.drop(1).count(:extraction_failed) >= 2 && states.drop(1).none?(:completed)
        last_success = states.rindex(:completed)
        interior = last_success && states.take(last_success).include?(:extraction_failed)
        state, priority = if scope_complete && failures == states.size
          ["all_family_roots_failed", 1]
        elsif failures >= 2 && successes.zero?
          ["suspected_calendar_change", 1]
        elsif later_failure
          ["suspected_pagination_change", 1]
        elsif interior
          ["interior_or_scattered_failure", 2]
        elsif failures.positive? && successes.positive? && pending.zero? && contiguous && states.drop(last_success + 1).all?(:extraction_failed)
          ["trailing_failure_unverified_empty", nil]
        elsif failures.positive?
          ["partial_failure", nil]
        else
          ["no_recorded_extraction_failure", nil]
        end
        { language: ordered.first.last[:page].language, source_ids: ordered.first.last[:membership].map(&:first).uniq,
          state: state, priority: priority, contiguous_numbering: contiguous, registered_pages: numbers,
          completed_pages: ordered.filter_map { |number, row| number if row[:state] == :completed },
          failed_pages: ordered.filter_map { |number, row| number if row[:state] == :extraction_failed },
          failed_webpage_ids: ordered.filter_map { |_, row| row[:id] if row[:state] == :extraction_failed },
          unresolved_pages: ordered.filter_map { |number, row| number if row[:state] == :unresolved },
          publisher_empty: "unverified" }
      end
    end

    def self.signature_for(page, membership)
      uri = URI.parse(page.url.to_s)
      return unless uri.scheme.in?(%w[http https]) && uri.host.present? && !uri.userinfo && !uri.fragment
      params = URI.decode_www_form(uri.query.to_s)
      page_params = params.select { |key, _| ResourceLists::NumberedPageQuery.page_key?(key) }
      path = uri.path.to_s.sub(%r{/+\z}, "")
      match = PATH_PAGE.match(path)
      return if page_params.size > 1 || (match && page_params.any?)
      return if page_params.any? && !page_params.first.last.match?(/\A\d+\z/)
      explicit = match.present? || page_params.any?
      number = match ? match[3].to_i : page_params.first&.last&.to_i
      # Normalize only the established page grammar and retain every filter.
      # Distinct pagination parameters/grammars cannot be merged into one
      # family when more than one exists (rejected by family_patterns).
      base = match ? match[1] : path
      filters = (params - page_params).sort
      key = [page.website_id, page.discovery_target_website_id, page.language,
        uri.scheme, uri.host.downcase, uri.port, base, filters, membership]
      [key, number, explicit, match ? "path:#{match[2].downcase}" : page_params.first&.first]
    rescue URI::InvalidURIError, ArgumentError, TypeError
      nil
    end
    private_class_method :family_patterns, :signature_for
  end
end
