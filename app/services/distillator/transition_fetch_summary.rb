module Distillator
  # Read only the completed run's recorded evidence, never current cache health.
  class TransitionFetchSummary
    Result = Struct.new(:selected, :attempted, :condenser_succeeded, :wringer_available,
      :paired, :compared, :fresh, :issues, :wringer_retries, :coverage_complete, :coverage_basis, keyword_init: true)

    def self.call(fetch_details:, statement_details:)
      fetch = fetch_details.to_h.with_indifferent_access
      statements = statement_details.to_h.with_indifferent_access
      raw_rows = Array(fetch[:representative_url_results])
      selected = fetch[:representative_webpage_count] || statements[:representative_webpage_count] || raw_rows.length
      rows, coverage_complete, coverage_basis = qualify_rows(fetch, raw_rows, selected.to_i)
      count = ->(field, &predicate) { coverage_complete && rows.all? { |row| row[field].present? } ? rows.count(&predicate) : nil }
      profiles = ->(row) { [row, row[:optional_fetch]].compact }
      native = count.call(:fetch_status) { |row| profiles.call(row).all? { |profile| profile[:fetch_status] == "passed" } }
      legacy = count.call(:legacy_lookup_status) do |row|
        profiles.call(row).all? { |profile| profile[:legacy_lookup_status] == "ok" && !profile[:compare_missing].to_h.with_indifferent_access[:legacy] }
      end
      paired = if !native.nil? && !legacy.nil?
        rows.count { |row| profiles.call(row).all? { |profile| profile[:fetch_status] == "passed" && profile[:legacy_lookup_status] == "ok" && !profile[:compare_missing].to_h.values.any? } }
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
      shared_missing, other = rows.partition { |row| fresh && TransitionExclusionReview.shared_source_missing?(row) }
      issues = other.flat_map { |row| issues_for(row) } + shared_missing.map { |row| shared_source_issue(row) }
      rows.each do |row|
        optional = row[:optional_fetch]
        next unless optional
        next if optional[:fetch_reason] == "primary_fetch_prevented_optional_fetch"

        issues.concat(issues_for(optional).map { |issue| issue.merge(profile_role: "optional_rendered", source_ids: optional[:source_ids]) })
      end
      if raw_rows.any? && !coverage_complete
        issues << { backend: "Transition check", code: "receipt_coverage_unverified", kind: "evidence_incomplete",
          reason: "Recorded receipts do not establish complete unique selected Webpage coverage.",
          action: "Inspect the recorded scope and receipts; do not infer publisher failure." }
      end
      Result.new(selected: selected.to_i, attempted: attempts, condenser_succeeded: native,
        wringer_available: legacy, paired: paired, compared: statements[:compared_webpage_count],
        fresh: fresh, issues: issues, wringer_retries: rows.filter_map { |row| wringer_retry(row) },
        coverage_complete: coverage_complete, coverage_basis: coverage_basis)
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
    private_class_method :issues_for, :shared_source_issue, :action_for, :wringer_retry, :qualify_rows
  end
end
