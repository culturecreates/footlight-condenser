require "test_helper"

class Distillator::TransitionFetchSummaryTest < ActiveSupport::TestCase
  test "nine attempts and eight successful native fetches identify the actual failed URL" do
    rows = successful_rows
    rows[2].merge!(fetch_status: "failed", fetch_reason: "network_failure", http_response_code: 503,
      condenser_error: "Service unavailable")
    result = summarize(rows)
    assert_equal 9, result.attempted
    assert_equal 8, result.condenser_succeeded
    assert_equal 9, result.wringer_available
    assert_equal 8, result.paired
    assert_equal 8, result.compared
    assert_equal ["https://example.org/event/2"], result.issues.map { |issue| issue[:url] }
    assert_equal "Condenser", result.issues.first[:backend]
    assert_equal 503, result.issues.first[:http_code]
    assert_equal "Service unavailable", result.issues.first[:reason]
  end

  test "a Wringer failure is distinct from nine successful Condenser fetches" do
    rows = successful_rows
    rows[4].merge!(legacy_lookup_status: "unreachable", legacy_lookup_error: "Fresh Wringer request timed out",
      compare_missing: { "legacy" => true }, legacy_fetch: { upstream_http_code: 503 })
    result = summarize(rows)
    assert_equal 9, result.condenser_succeeded
    assert_equal 8, result.wringer_available
    assert_equal 8, result.paired
    assert_equal "Wringer", result.issues.first[:backend]
    assert_equal "https://example.org/event/4", result.issues.first[:url]
    assert_includes result.issues.first[:reason], "timed out"
  end

  test "Wringer endpoint 404 does not become a source URL retirement recommendation" do
    rows = successful_rows
    rows[0].merge!(legacy_lookup_status: "unreachable", legacy_fetch: { response_http_code: 404 },
      legacy_lookup_error: "Fresh Wringer request returned HTTP 404")
    issue = summarize(rows).issues.sole
    assert_nil issue[:http_code]
    assert_equal 404, issue[:wringer_response_http_code]
    assert_equal "wringer_endpoint_http_404", issue[:code]
    assert_includes issue[:action], "Wringer service"
    refute_includes issue[:action], "still valid"
  end

  test "a missing snapshot is not counted as available even if a stale status says ok" do
    rows = successful_rows
    rows[0][:compare_missing] = { "legacy" => true }
    result = summarize(rows)
    assert_equal 8, result.wringer_available
    assert_equal 8, result.paired
  end

  test "deadline before an attempt is a check runtime problem rather than a backend failure" do
    rows = successful_rows
    rows[8].merge!(attempted_condenser_fetch: false, fetch_status: "failed",
      fetch_reason: "transition_check_timeout_budget_exceeded", legacy_lookup_status: nil)
    result = summarize(rows)
    assert_equal "Transition check", result.issues.first[:backend]
    assert_includes result.issues.first[:reason], "before this URL was fetched"
    assert_nil result.wringer_available
  end

  test "older evidence without per-URL results does not invent successful retrievals" do
    result = Distillator::TransitionFetchSummary.call(fetch_details: { representative_webpage_count: 9, fetch_attempted_webpage_count: 9 }, statement_details: {})
    assert_equal 9, result.attempted
    assert_nil result.condenser_succeeded
    assert_nil result.wringer_available
    assert_nil result.paired
    assert_empty result.issues
  end

  test "removed source URLs give a validity check rather than a blind retry" do
    rows = successful_rows
    rows[0].merge!(fetch_status: "failed", fetch_reason: "http_404", http_response_code: 404)
    assert_includes summarize(rows).issues.first[:action], "still valid"
  end

  test "fresh source 404 and 410 responses from both backends are one source availability finding" do
    rows = successful_rows
    rows[0].merge!(fetch_status: "failed", http_response_code: 404, fetch_reason: "http_404", legacy_lookup_status: "unreachable",
      condenser_fetch: { cache_hit: false, fetch_path: "native" },
      legacy_fetch: { upstream_http_code: 410, response_http_code: 200, force_scrape: true })
    issue = summarize(rows).issues.sole
    assert_equal "shared_source_unavailable", issue[:code]
    assert_equal "Both backends", issue[:backend]
    assert_equal [404, 410], issue.values_at(:condenser_http_code, :wringer_http_code)

    rows[0][:legacy_fetch][:force_scrape] = false
    assert_equal %w[http_404 http_410], summarize(rows).issues.pluck(:code)
  end

  test "successful HTTP rejected as a challenge is distinguished from a network failure" do
    rows = successful_rows
    rows[0].merge!(fetch_status: "failed", fetch_reason: "captcha_detected", http_response_code: 200,
      condenser_error: "system_cloudflare; cloudflare; system_captcha; captcha")
    issue = summarize(rows).issues.sole
    assert_equal "challenge", issue[:kind]
    assert_equal "Content was rejected as a Cloudflare/CAPTCHA challenge.", issue[:summary]
    assert_includes issue[:action], "confirm whether"
    assert_includes issue[:reason], "system_cloudflare"
  end

  test "historical partial receipts retain unique observed problems without claiming aggregate coverage" do
    rows = successful_rows
    rows[2].merge!(fetch_status: "failed", fetch_reason: "network_failure", http_response_code: 503)
    rows[1] = rows[0].dup
    result = summarize(rows)
    assert_equal false, result.coverage_complete
    assert_equal "historical_distinct_urls", result.coverage_basis
    assert_nil result.attempted
    assert_nil result.condenser_succeeded
    assert_nil result.wringer_available
    assert_nil result.paired
    assert_equal ["https://example.org/event/2"], result.issues.select { |issue| issue[:backend] == "Condenser" }.pluck(:url)
    assert_includes result.issues.pluck(:code), "receipt_coverage_unverified"
  end

  test "modern receipt coverage verifies saved pairs regardless of row order" do
    rows = successful_rows.each_with_index.map { |row, index| row.merge(webpage_id: index + 1) }
    details = { representative_webpage_count: 9, fetch_basis: "fresh_both",
      receipt_identity_basis: "webpage_id_and_url_v1", representative_webpages: rows.pluck(:url),
      representative_webpage_ids: rows.pluck(:webpage_id), representative_url_results: rows.reverse,
      fetch_attempted_webpage_count: 8 }
    result = Distillator::TransitionFetchSummary.call(fetch_details: details, statement_details: {})
    assert_equal true, result.coverage_complete
    assert_equal "webpage_id_and_url", result.coverage_basis
    assert_equal 9, result.attempted, "Explicit per-row attempts take precedence over a stale aggregate"
    assert_equal 9, result.paired
    assert_empty result.issues

    rows[1][:webpage_id], rows[2][:webpage_id] = rows[2][:webpage_id], rows[1][:webpage_id]
    result = Distillator::TransitionFetchSummary.call(fetch_details: details, statement_details: {})
    assert_equal false, result.coverage_complete
    assert_nil result.paired
    assert_includes result.issues.pluck(:code), "receipt_coverage_unverified"
  end

  test "historical URL scope rejects a substituted receipt despite a complete distinct row count" do
    rows = successful_rows
    urls = rows.pluck(:url)
    rows.last[:url] = "https://example.org/unselected"
    result = Distillator::TransitionFetchSummary.call(fetch_details: { representative_webpage_count: 9,
      representative_webpages: urls, representative_url_results: rows }, statement_details: {})
    assert_equal false, result.coverage_complete
    assert_equal "historical_url_scope", result.coverage_basis
    assert_nil result.paired
  end

  test "an unrecorded optional backend outcome is unknown rather than an observed failure" do
    rows = successful_rows
    rows.first[:optional_fetch] = { url: rows.first[:url], fetch_status: "passed",
      attempted_condenser_fetch: true, render_js: true }
    result = summarize(rows)
    assert_equal 9, result.attempted
    assert_equal 9, result.condenser_succeeded
    assert_nil result.wringer_available
    assert_nil result.paired
  end

  test "an explicitly unattempted receipt cannot claim successful retrieval or a paired snapshot" do
    rows = successful_rows
    rows.first[:attempted_condenser_fetch] = false
    result = summarize(rows)
    assert_equal 8, result.attempted
    assert_nil result.condenser_succeeded
    assert_nil result.paired
    assert result.issues.any? { |issue| issue[:backend] == "Transition check" && issue[:url] == rows.first[:url] }
    refute result.issues.any? { |issue| issue[:backend] == "Condenser" }
  end

  test "a mismatched optional profile receipt cannot verify the parent webpage pair" do
    rows = successful_rows.each_with_index.map { |row, index| row.merge(webpage_id: index + 1) }
    rows.first[:optional_fetch] = rows.second.merge(render_js: true, source_ids: [123])
    result = Distillator::TransitionFetchSummary.call(fetch_details: { representative_webpage_count: 9,
      fetch_basis: "fresh_both", receipt_identity_basis: "webpage_id_and_url_v1",
      representative_webpages: rows.pluck(:url), representative_webpage_ids: rows.pluck(:webpage_id),
      representative_url_results: rows }, statement_details: {})
    assert_equal 9, result.attempted
    assert_nil result.paired
    assert result.issues.any? { |issue| issue[:backend] == "Transition check" &&
      issue[:profile_role] == "optional_rendered" && issue[:url] == rows.first[:url] }
  end

  test "duplicated Statement page outcomes cannot certify a complete comparison count" do
    rows = successful_rows.each_with_index.map { |row, index| row.merge(webpage_id: index + 1) }
    scope = { representative_webpage_count: 9, receipt_identity_basis: "webpage_id_and_url_v1",
      representative_webpages: rows.pluck(:url), representative_webpage_ids: rows.pluck(:webpage_id) }
    fetch = scope.merge(fetch_basis: "fresh_both", representative_url_results: rows)
    comparisons = rows.map { |row| row.slice(:webpage_id, :url).merge(status: "passed") }
    details = scope.merge(compared_webpage_count: 9, representative_url_statement_results: comparisons)
    assert_equal 9, Distillator::TransitionFetchSummary.call(fetch_details: fetch, statement_details: details).compared
    comparisons[1] = comparisons.first.dup
    result = Distillator::TransitionFetchSummary.call(fetch_details: fetch, statement_details: details)
    assert_equal 9, result.paired, "Independent fetch evidence remains valid"
    assert_nil result.compared
  end

  test "historical aggregate comparison count cannot exceed the selected sample" do
    result = Distillator::TransitionFetchSummary.call(fetch_details: { representative_webpage_count: 9,
      representative_url_results: successful_rows }, statement_details: { compared_webpage_count: 10 })
    assert_nil result.compared
  end

  test "contradictory profile evidence does not hide an independently observed fetch failure" do
    rows = successful_rows
    rows.first[:attempted_condenser_fetch] = false
    rows[2].merge!(fetch_status: "failed", fetch_reason: "network_failure", http_response_code: 503)
    result = summarize(rows)
    assert_nil result.paired
    assert_equal 8, result.attempted
    issue = result.issues.find { |entry| entry[:backend] == "Condenser" }
    assert_equal rows[2][:url], issue.fetch(:url)
    assert_equal 503, issue.fetch(:http_code)
    assert_includes result.issues.pluck(:code), "contradictory_fetch_attempt"
  end

  test "independent statement coverage distinguishes compared pages from inconclusive pages" do
    rows = successful_rows.each_with_index.map { |row, index| row.merge(webpage_id: index + 1) }
    scope = { representative_webpage_count: 9, receipt_identity_basis: "webpage_id_and_url_v1",
      representative_webpages: rows.pluck(:url), representative_webpage_ids: rows.pluck(:webpage_id) }
    fetch = scope.merge(fetch_basis: "fresh_both", representative_url_results: rows)
    comparisons = rows.map { |row| row.slice(:webpage_id, :url).merge(status: "passed") }
    comparisons.last[:status] = "inconclusive"
    statements = scope.merge(compared_webpage_count: 8, representative_url_statement_results: comparisons)
    result = Distillator::TransitionFetchSummary.call(fetch_details: fetch, statement_details: statements)
    assert_equal 9, result.paired
    assert_equal 8, result.compared

    result = Distillator::TransitionFetchSummary.call(fetch_details: fetch, statement_details: statements.merge(compared_webpage_count: 9))
    assert_equal 9, result.paired
    assert_nil result.compared
  end

  private

  def successful_rows
    9.times.map { |id| { url: "https://example.org/event/#{id}", fetch_status: "passed", attempted_condenser_fetch: true,
      legacy_lookup_status: "ok", compare_missing: { legacy: false, condenser: false } } }
  end

  def summarize(rows)
    Distillator::TransitionFetchSummary.call(fetch_details: { representative_webpage_count: 9, fetch_basis: "fresh_both",
      fetch_attempted_webpage_count: 9, representative_url_results: rows }, statement_details: { compared_webpage_count: 8 })
  end
end
