module Distillator
  # Read only the completed run's recorded evidence, never current cache health.
  class TransitionFetchSummary
    Result = Struct.new(:selected, :attempted, :condenser_succeeded, :wringer_available,
      :paired, :compared, :fresh, :issues, :wringer_retries, :coverage_complete, :coverage_basis,
      :cache_comparison_issues, keyword_init: true)

    def self.call(fetch_details:, statement_details:)
      fetch = fetch_details.to_h.with_indifferent_access
      statements = statement_details.to_h.with_indifferent_access
      raw_rows = Array(fetch[:representative_url_results])
      selected = fetch[:representative_webpage_count] || statements[:representative_webpage_count] || raw_rows.length
      rows, coverage_complete, coverage_basis = qualify_rows(fetch, raw_rows, selected.to_i)
      profile_issues = []
      profiles = rows.map do |row|
        primary = qualify_profile(row, row, optional: false, issues: profile_issues)
        row[:optional_fetch].nil? ? [primary] :
          [primary, qualify_profile(row, row[:optional_fetch], optional: true, issues: profile_issues)]
      end
      count = ->(&predicate) do
        outcomes = profiles.map { |group| group.map(&predicate) }
        coverage_complete && outcomes.flatten.none?(&:nil?) ? outcomes.count { |group| group.all? } : nil
      end
      native = count.call { |profile| native_available(profile) }
      legacy = count.call { |profile| legacy_available(profile) }
      paired = if !native.nil? && !legacy.nil?
        count.call do |profile|
          native_available(profile) && legacy_available(profile) && !profile[:compare_missing].to_h.values.any?
        end
      end
      attempts = if coverage_complete
        if rows.all? { |row| [true, false].include?(row[:attempted_condenser_fetch]) }
          rows.count { |row| row[:attempted_condenser_fetch] }
        else
          fetch[:fetch_attempted_webpage_count]
        end
      elsif raw_rows.empty?
        # Preserve explicitly recorded legacy aggregate attempts, not a new estimate.
        fetch[:fetch_attempted_webpage_count]
      end
      fresh = fetch[:fetch_basis] == "fresh_both"
      primary_rows = profiles.filter_map(&:first)
      shared_missing, other = primary_rows.partition { |row| fresh && TransitionExclusionReview.shared_source_missing?(row) }
      issues = other.flat_map { |row| issues_for(row) } + shared_missing.map { |row| shared_source_issue(row) }
      profiles.each do |group|
        optional = group[1]
        next unless optional
        next if optional[:fetch_reason] == "primary_fetch_prevented_optional_fetch"

        issues.concat(issues_for(optional).map { |issue| issue.merge(profile_role: "optional_rendered", source_ids: optional[:source_ids]) })
      end
      issues.concat(profile_issues)
      compared = compared_count(fetch, statements, selected.to_i)
      if raw_rows.any? && !coverage_complete
        issues << { backend: "Transition check", code: "receipt_coverage_unverified", kind: "evidence_incomplete",
          reason: "Recorded receipts do not establish complete unique selected Webpage coverage.",
          action: "Inspect the recorded scope and receipts; do not infer publisher failure." }
      end
      Result.new(selected: selected.to_i, attempted: attempts, condenser_succeeded: native,
        wringer_available: legacy, paired: paired, compared: compared,
        fresh: fresh, issues: issues, wringer_retries: primary_rows.filter_map { |row| wringer_retry(row) },
        coverage_complete: coverage_complete, coverage_basis: coverage_basis,
        cache_comparison_issues: primary_rows.filter_map { |row| cache_comparison_issue(row) })
    end

    # Historical URL-only receipts remain usable at their recorded scope; never
    # resolve them against today's inventory. Modern receipts must agree with
    # the saved ID/URL pairs. Ambiguous rows are not individually authoritative.
    def self.qualify_rows(fetch, raw_rows, selected)
      rows = raw_rows.select { |row| row.is_a?(Hash) }.map(&:with_indifferent_access)
      urls = fetch[:representative_webpages]
      ids = fetch[:representative_webpage_ids]
      modern = fetch[:receipt_identity_basis] == "webpage_id_and_url_v1" || fetch.key?(:representative_webpage_ids)
      basis = modern ? "webpage_id_and_url" : (urls.nil? ? "historical_distinct_urls" : "historical_url_scope")
      scope_valid = urls.nil? || (urls.is_a?(Array) && urls.length == selected &&
        urls.all? { |url| url.is_a?(String) && url.present? } && urls.uniq.length == selected)
      if modern
        scope_valid &&= urls.is_a?(Array) && ids.is_a?(Array) && ids.length == selected &&
          ids.all? { |id| id.is_a?(Integer) && id.positive? } && ids.uniq.length == selected
      end
      return [[], false, basis] unless scope_valid

      expected = ids.zip(urls).to_h if modern
      expected_urls = urls&.to_set
      by_url = rows.group_by { |row| row[:url] }
      by_id = rows.select { |row| row[:webpage_id].present? }.group_by { |row| row[:webpage_id] }
      qualified = rows.select do |row|
        url = row[:url]
        id = row[:webpage_id]
        url.is_a?(String) && url.present? && by_url.fetch(url).one? &&
          (id.blank? || by_id.fetch(id).one?) &&
          (!expected_urls || expected_urls.include?(url)) &&
          (!modern || expected[id] == url)
      end
      [qualified, selected.positive? && raw_rows.length == selected && qualified.length == selected, basis]
    end

    # Keep attempt accounting separate from outcome qualification. A malformed
    # optional receipt must not erase the parent's valid attempt or issue.
    def self.qualify_profile(parent, profile, optional:, issues:)
      valid = profile.is_a?(Hash) && profile[:url] == parent[:url] &&
        (!optional || profile[:webpage_id] == parent[:webpage_id])
      contradictory = valid && profile[:attempted_condenser_fetch] == false &&
        (profile[:fetch_status] == "passed" || profile[:legacy_lookup_status] == "ok")
      return profile if valid && !contradictory

      issues << { url: parent[:url], webpage_id: parent[:webpage_id], backend: "Transition check",
        profile_role: optional ? "optional_rendered" : "primary",
        code: contradictory ? "contradictory_fetch_attempt" : "fetch_profile_identity_unverified",
        kind: "evidence_incomplete", reason: "Recorded acquisition profile is inconsistent.",
        action: "Inspect the recorded acquisition receipts; publisher availability is unknown." }
      nil
    end

    def self.native_available(profile)
      return nil unless profile && %w[passed failed].include?(profile[:fetch_status])

      profile[:fetch_status] == "passed"
    end

    def self.legacy_available(profile)
      return nil unless profile && profile[:legacy_lookup_status].present?

      profile[:legacy_lookup_status] == "ok" && !profile[:compare_missing].to_h.with_indifferent_access[:legacy]
    end

    # Statement phase accounting is independent of fetch availability. A valid
    # count describes completed page comparisons, not verified semantic values.
    def self.compared_count(fetch, statements, selected)
      count = statements[:compared_webpage_count]
      return nil unless count.is_a?(Integer) && count.between?(0, selected)
      return nil if statements[:representative_webpage_count] && statements[:representative_webpage_count].to_i != selected

      if statements.key?(:representative_url_statement_results)
        rows, complete, = statement_receipt_coverage(fetch_details: fetch, statement_details: statements, selected: selected)
        return nil unless complete
        return nil unless rows.all? { |row| %w[passed warning failed unverified inconclusive blocked_by_fetch].include?(row[:status]) }
        return nil unless rows.count { |row| row[:status].in?(%w[passed warning failed unverified]) } == count
      elsif statements[:receipt_identity_basis] == "webpage_id_and_url_v1"
        return nil
      end
      count
    end

    # Shared scope qualification for retained Statement observations. Partial
    # unique rows may support local observations, never aggregate completion.
    def self.statement_receipt_coverage(fetch_details:, statement_details:, selected:)
      fetch = fetch_details.to_h.with_indifferent_access
      statements = statement_details.to_h.with_indifferent_access
      return [[], false, "scope_unverified"] unless selected.is_a?(Integer) && selected.positive?
      return [[], false, "scope_unverified"] if [fetch, statements].any? do |details|
        details[:representative_webpage_count] && details[:representative_webpage_count].to_i != selected
      end

      keys = %i[representative_webpages representative_webpage_ids receipt_identity_basis]
      scope = fetch.slice(*keys).merge(statements.slice(*keys)) do |_, left, right|
        return [[], false, "scope_unverified"] if left != right
        left
      end
      qualify_rows(scope, Array(statements[:representative_url_statement_results]), selected)
    end

    # Cache comparison findings must use the same qualified primary receipts
    # as fetch findings. Contradictory page outcomes are not authoritative.
    def self.cache_comparison_issue(row)
      status = row[:comparison_status]
      return unless status.in?(%w[failed review unknown missing]) && row[:fetch_status] != "failed"
      return if row[:legacy_lookup_status].present? && row[:legacy_lookup_status] != "ok"

      summary = row[:compare_summary].to_h.with_indifferent_access
      fields = summary.values_at(:blocking_regressions, :review_needed_diffs, :unknown_diffs, :operational_failures).flatten.compact.uniq
      { code: "cache_comparison_#{status}", url: row[:url], status: status,
        fields: fields.presence, reason: summary[:primary_reason] }
    end

    def self.wringer_retry(row)
      fetch = row[:legacy_fetch].to_h.with_indifferent_access
      attempts = Array(fetch[:attempts])
      return if attempts.length < 2 && fetch[:retry_stopped].blank?

      { url: row[:url], attempts: attempts, recovered: fetch[:recovered] == true, retry_stopped: fetch[:retry_stopped] }.compact
    end

    def self.shared_source_issue(row)
      condenser = row[:http_response_code]
      wringer = row.dig(:legacy_fetch, :upstream_http_code)
      { url: row[:url], backend: "Both backends", code: "shared_source_unavailable",
        reason: "The source URL returned HTTP #{condenser} to Condenser and HTTP #{wringer} to Wringer.",
        action: "Verify whether the source URL is retired or has moved before recording a reviewed exclusion.",
        condenser_http_code: condenser, wringer_http_code: wringer }
    end

    def self.issues_for(row)
      issues = []
      if %w[missing_fetch_evidence duplicate_fetch_evidence fetch_evidence_identity_mismatch invalid_fetch_evidence].include?(row[:fetch_reason])
        return [{ url: row[:url], webpage_id: row[:webpage_id], backend: "Transition check",
          reason: row[:fetch_reason].humanize, code: row[:fetch_reason], kind: "evidence_incomplete",
          action: "Rerun the check and verify receipt coverage; publisher availability is unknown.", http_code: nil }]
      end
      if row[:fetch_reason] == "transition_check_timeout_budget_exceeded"
        reason = row[:attempted_condenser_fetch] == false ? "Runtime budget reached before this URL was fetched." : "Runtime budget reached without a completed fetch result for this URL."
        return [{ url: row[:url], backend: "Transition check", reason: reason,
          code: row[:fetch_reason], action: "Rerun the check with a smaller sample or a longer runtime budget.", http_code: nil }]
      end
      if row[:fetch_status] == "failed"
        code = row[:http_response_code]
        reason = row[:condenser_error].presence
        reason ||= if code.to_i >= 400
          "The source returned HTTP #{code}."
        elsif row[:fetch_reason].to_s.in?(%w[failed cache_health_failed])
          "No usable fresh HTML was obtained. A detailed error was not recorded in this run."
        else
          row[:fetch_reason].to_s.humanize.presence || "Fetch failed; no further error was recorded."
        end
        confirmed_challenge = row.dig(:condenser_fetch, :cloudflare, :cf_mitigated) == "challenge"
        challenge = confirmed_challenge || [row[:fetch_reason], reason].join(" ").match?(/captcha|cloudflare/i)
        issues << { url: row[:url], backend: "Condenser", reason: reason, http_code: code,
          code: challenge ? "challenge" : (row[:fetch_reason].presence || "fetch_failed"),
          kind: challenge ? "challenge" : "fetch_failure",
          summary: challenge ? "Content was rejected as a Cloudflare/CAPTCHA challenge." : reason,
          action: confirmed_challenge ? "Share the recorded Cloudflare request details with site IT before rerunning the check." : action_for(code, [row[:fetch_reason], reason].join(" ")) }
      end
      if row[:legacy_lookup_status].present? && row[:legacy_lookup_status] != "ok"
        metadata = row[:legacy_fetch].to_h.with_indifferent_access
        code = metadata[:upstream_http_code].presence
        service_code = metadata[:response_http_code].presence
        reason = row[:legacy_lookup_error].presence || "Wringer snapshot unavailable: #{row[:legacy_lookup_status].to_s.humanize.downcase}."
        service_failed = code.nil? && service_code.to_i >= 400
        issue_code = if code.to_i >= 400
          "http_#{code}"
        elsif service_failed
          "wringer_endpoint_http_#{service_code}"
        else
          "wringer_#{row[:legacy_lookup_status]}"
        end
        action = if row[:legacy_lookup_status] == "missing_config"
          "Configure the Wringer endpoint, then rerun the check."
        elsif service_failed
          "Inspect the Wringer service or endpoint before retrying the transition check."
        else
          action_for(code, reason)
        end
        issues << { url: row[:url], backend: "Wringer", reason: reason, http_code: code,
          wringer_response_http_code: service_code, code: issue_code, action: action }
      end
      issues
    end

    def self.action_for(code, reason)
      return "Check whether this event URL is still valid, then rerun the check." if code.to_i.in?([404, 410])
      return "Inspect the recorded response to confirm whether it is a challenge page, then rerun the check." if reason.to_s.match?(/captcha|cloudflare/i)
      return "Resolve the rendering problem, then rerun the check." if reason.to_s.match?(/phantomjs|renderer/i)

      "Retry the transition check; both backends will fetch fresh results again."
    end
    private_class_method :issues_for, :shared_source_issue, :action_for, :wringer_retry, :qualify_rows,
      :qualify_profile, :native_available, :legacy_available, :compared_count, :cache_comparison_issue
  end
end
