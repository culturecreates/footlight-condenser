# frozen_string_literal: true

module ResourceLists
  # Read-only quality triage of historical Wringer HTML. A 200 and a byte
  # threshold are never sufficient to call an Event extraction valid.
  # No cache writes, network requests, Event removal or import authorization.
  class OfflineCachedPageAudit
    MIN_BODY_BYTES = 512
    SMALL_RATIO = 0.4
    Result = Data.define(:status, :bytes, :reasons, :http_code)

    def self.call(body:, http_code:, reference_bytes: nil, successful_refresh: nil)
      reasons = []
      bytes = body.is_a?(String) ? body.bytesize : 0
      code = http_code.to_i
      # Legacy Wringer retains its last successful HTML after a failed refresh;
      # http_response_code is the *last attempt*, not necessarily the body status.
      if !code.between?(200, 299)
        reasons << (successful_refresh.present? && bytes.positive? ?
          "last_attempt_failed_last_good_retained" : "http_not_success")
      end
      reasons << "missing_or_short_html" if bytes < MIN_BODY_BYTES
      reasons << "missing_html_structure" unless body.is_a?(String) &&
        body.match?(/<(?:!doctype|html|head|body|main|article|section|div)\b/i)
      if reference_bytes.is_a?(Numeric) && reference_bytes.positive? && bytes < reference_bytes * SMALL_RATIO
        reasons << "unusually_small_vs_site_median"
      end
      if body.is_a?(String) && body.present?
        evidence = Distillator::PageEvidence.call(body: body)
        reasons.concat(evidence.reasons) if evidence.flagged?
      end
      status = if reasons.any? { |reason| reason.in?(%w[http_not_success missing_or_short_html missing_html_structure
          challenge_page_identity browser_verification_text missing_site_navigation noindex_page]) }
        "unusable"
      elsif reasons.any?
        "review"
      else
        "candidate"
      end
      Result.new(status: status, bytes: bytes, reasons: reasons.uniq, http_code: http_code)
    end

    def self.audit(rows)
      # Rows are offline records: { url:, body:, http_code:, language: }.
      # Never include cached HTML in the returned diagnostic.
      sizes = rows.filter_map do |row|
        body = row[:body]
        body.bytesize if body.is_a?(String) && body.bytesize >= MIN_BODY_BYTES &&
          (row[:http_code].to_i.between?(200, 299) || row[:successful_refresh].present?)
      end.sort
      median = sizes.empty? ? nil : sizes[sizes.length / 2]
      checks = rows.map do |row|
        result = call(body: row[:body], http_code: row[:http_code], reference_bytes: median,
          successful_refresh: row[:successful_refresh])
        { language: row[:language], status: result.status, bytes: result.bytes, reasons: result.reasons }
      end
      { "total" => rows.size, "median_candidate_bytes" => median,
        "statuses" => checks.map { |row| row.fetch(:status) }.tally,
        "reasons" => checks.flat_map { |row| row.fetch(:reasons) }.tally,
        "by_language" => checks.group_by { |row| row.fetch(:language).to_s }
          .transform_values { |entries| entries.map { |row| row.fetch(:status) }.tally },
        "note" => "candidate means inspectable cached HTML, not verified live content or successfully extracted Dates" }
    end
  end
end
