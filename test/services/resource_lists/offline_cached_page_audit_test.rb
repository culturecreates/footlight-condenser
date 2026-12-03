# frozen_string_literal: true

require "test_helper"

module ResourceLists
  class OfflineCachedPageAuditTest < ActiveSupport::TestCase
    def event_html(extra = "")
      "<html><head><title>Performance</title></head><body><nav><a href='/'>Home</a></nav><main><h1>Event</h1>#{'Event content ' * 100}#{extra}</main></body></html>"
    end

    test "200 and structurally plausible cached HTML is a candidate, not parity proof" do
      result = OfflineCachedPageAudit.call(body: event_html, http_code: 200)
      assert_equal "candidate", result.status
      assert_equal event_html.bytesize, result.bytes
      assert_empty result.reasons
    end

    test "short HTML with status 200 is unusable and never interpreted as old Event" do
      result = OfflineCachedPageAudit.call(body: "<html><body>Checking</body></html>", http_code: 200)
      assert_equal "unusable", result.status
      assert_includes result.reasons, "missing_or_short_html"
    end

    test "Cloudflare-like browser challenge is rejected despite HTTP 200" do
      body = "<html><head><title>Just a moment, please</title><meta name='robots' content='noindex'></head>" \
        "<body><h1>Checking your browser</h1>Verify you are human. Complete the captcha.</body></html>"
      result = OfflineCachedPageAudit.call(body: body, http_code: 200)
      assert_equal "unusable", result.status
      assert_includes result.reasons, "challenge_page_identity"
    end

    test "large bytes do not override bad HTTP status" do
      result = OfflineCachedPageAudit.call(body: event_html, http_code: 503)
      assert_equal "unusable", result.status
      assert_includes result.reasons, "http_not_success"
    end

    test "small relative to expected baseline triggers review even with valid structure" do
      result = OfflineCachedPageAudit.call(body: event_html, http_code: 200,
        reference_bytes: event_html.bytesize * 5)
      assert_equal "review", result.status
      assert_includes result.reasons, "unusually_small_vs_site_median"
    end

    test "aggregate report contains no HTML and keeps language split" do
      report = OfflineCachedPageAudit.audit([
        { url: "https://example.org/fr/event", language: "fr", body: event_html, http_code: 200 },
        { url: "https://example.org/en/event", language: "en", body: nil, http_code: 200 }
      ])
      assert_equal 2, report.fetch("total")
      assert_equal 1, report.dig("statuses", "candidate")
      assert_equal 1, report.dig("statuses", "unusable")
      assert_equal({ "candidate" => 1 }, report.dig("by_language", "fr"))
      refute_includes report.to_s, "Performance"
    end
  end
end
