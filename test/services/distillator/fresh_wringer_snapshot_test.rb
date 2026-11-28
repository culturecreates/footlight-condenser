require "test_helper"

class Distillator::FreshWringerSnapshotTest < ActiveSupport::TestCase
  include WebMock::API
  setup do
    WebMock.reset!
    @url = "https://example.org/event"
    @endpoint = Distillator::WringerEndpoint::Result.new(legacy_lookup_base_url: "https://legacy.example",
      compatibility_base_url: "https://condenser.example")
    Distillator::FreshWringerSnapshot.any_instance.stubs(:sleep)
  end

  test "forces a new scrape on the explicit legacy backend without cache lookup" do
    request = fresh_request.to_return(status: 200, body: { html: "<title>Updated</title>", http_code: 200 }.to_json)
    result = fetch
    assert_equal "ok", result[:status]
    assert_equal "remote_wringer_fresh", result[:source]
    assert_equal "<title>Updated</title>", result[:payload]["html"]
    assert result[:fetch][:requested_at]
    assert result[:fetch][:received_at]
    assert_equal true, result[:fetch][:force_scrape]
    assert_requested request, times: 1
    assert_not_requested :get, "https://legacy.example/websites.json"
    assert_not_requested :get, "https://condenser.example/websites/wring.json"
  end

  test "rendered and fragment options are explicit only when enabled" do
    request = stub_request(:get, "https://legacy.example/websites/wring.json")
      .with(query: { uri: @url, force_scrape: "true", use_phantomjs: "true", include_fragment: "true" })
      .to_return(body: { html: "rendered", http_code: 200 }.to_json)
    assert_equal "ok", fetch(render_js: true, include_fragment: true)[:status]
    assert_requested request, times: 1
  end

  test "honors short Retry-After and records recovery from a fresh response" do
    request = fresh_request.to_return(status: 429, headers: { "Retry-After" => "2" }).then
      .to_return(body: { html: "fresh HTML", http_code: 200 }.to_json)
    Distillator::FreshWringerSnapshot.any_instance.expects(:sleep).with(2)

    result = fetch

    assert_equal "fresh HTML", result[:payload]["html"]
    assert_equal true, result[:fetch][:recovered]
    assert_equal [429, 200], result[:fetch][:attempts].pluck(:response_http_code)
    assert_equal ["unreachable", "ok"], result[:fetch][:attempts].pluck(:status)
    assert result[:fetch][:attempts].all? { |attempt| attempt[:duration_ms] >= 0 && attempt[:requested_at].present? }
    assert_requested request, times: 2
  end

  test "exhausts retries for upstream HTTP failures without accepting cached HTML" do
    request = fresh_request.to_return(body: { html: "old cached HTML", http_code: 503 }.to_json)

    result = fetch

    assert_nil result[:payload]
    assert_equal false, result[:fetch][:recovered]
    assert_equal "attempt_limit", result[:fetch][:retry_stopped]
    assert_equal [200, 200, 200], result[:fetch][:attempts].pluck(:response_http_code)
    assert_equal [503, 503, 503], result[:fetch][:attempts].pluck(:upstream_http_code)
    assert_equal [0.5, 1.0, nil], result[:fetch][:attempts].pluck(:backoff_seconds)
    assert_requested request, times: 3
  end

  test "records a timed out request that recovers on retry" do
    request = fresh_request.to_raise(Net::ReadTimeout).then
      .to_return(body: { html: "fresh HTML", http_code: 200 }.to_json)

    result = fetch

    assert_equal true, result[:fetch][:recovered]
    assert_equal "Net::ReadTimeout", result[:fetch][:attempts].first[:error_class]
    assert_requested request, times: 2
  end

  test "leaves the fetch incomplete when Retry-After or the check budget prevents another request" do
    request = fresh_request.to_return(status: 429, headers: { "Retry-After" => "30" })

    assert_equal "retry_after_exceeds_limit", fetch[:fetch][:retry_stopped]
    assert_requested request, times: 1

    request = fresh_request.to_return(status: 502)
    assert_equal "transition_budget", fetch(retry_budget: -> { 0.25 })[:fetch][:retry_stopped]
    assert_requested request, times: 2
  end

  test "does not retry a missing source page or challenge" do
    responses = [
      { body: { html: "cached body", http_code: 404 }.to_json },
      { status: 503, headers: { "cf-mitigated" => "challenge" } },
      { body: { http_code: 503, signals: { blocking_issue_key: "system_queue_it" } }.to_json }
    ]
    responses.each do |response|
      fresh_request.to_return(response)
      result = fetch
      assert_nil result[:payload]
      assert_equal 1, result[:fetch][:attempts].size
    end
  end

  test "rejects last good HTML on upstream HTTP failure or missing status" do
    [503, 404, nil].each do |code|
      fresh_request.to_return(body: { html: "old cached HTML", http_code: code }.to_json)
      result = fetch
      assert_equal "unreachable", result[:status]
      assert_nil result[:payload]
      assert_includes result[:error], "cached HTML rejected"
    end
  end

  test "rejects unsuccessful service HTTP response even with a successful looking body" do
    fresh_request.to_return(status: 500, body: { html: "old cached HTML", http_code: 200 }.to_json)
    assert_nil fetch[:payload]
    assert_equal "unreachable", fetch[:status]
  end

  test "rejects explicit failed scrape signals and abort policy" do
    [{ network_status: "failed" }, { content_success: false }, { transport_success: "false" },
      { blocking_issue_key: "captcha_detected" }, { cache: "abort_update" }].each do |signals|
      fresh_request.to_return(body: { html: "old cached HTML", http_code: 200, signals: signals }.to_json)
      result = fetch
      assert_equal "unreachable", result[:status]
      assert_nil result[:payload]
    end
  end

  test "accepts informational renderer primary issue when transport and content succeeded" do
    fresh_request.to_return(body: {
      html: "<html><head><title>Event</title></head><body><main>Event content</main></body></html>",
      http_code: 200,
      signals: { network_status: "ok", transport_success: true, content_success: true,
        primary_issue_key: "legacy_phantomjs", primary_issue_severity: "info",
        renderer: "legacy_phantomjs" }
    }.to_json)
    result = fetch
    assert_equal "ok", result[:status], result[:error]
    assert_equal "legacy_phantomjs", result.dig(:payload, "signals", "primary_issue_key")
  end

  test "rejects unknown explicit blocking issue even with informational primary issue" do
    fresh_request.to_return(body: {
      html: "<html><title>Cached HTML</title></html>",
      http_code: 200,
      signals: { network_status: "ok", transport_success: true, content_success: true,
        primary_issue_key: "legacy_phantomjs", primary_issue_severity: "info",
        blocking_issue_key: "unknown_explicit_blocker" }
    }.to_json)
    result = fetch
    assert_equal "unreachable", result[:status]
    assert_nil result[:payload]
  end

  test "rejects bilingual browser challenges despite successful legacy HTTP responses" do
    [
      ["One moment, please...", "Please wait while your request is being verified..."],
      ["Un instant, s'il vous plaît…", "Votre demande est en cours de vérification, veuillez patienter…"]
    ].each do |title, message|
      html = "<html><head><title>#{title}</title></head><body><p>#{message}</p></body></html>"
      fresh_request.to_return(body: { html: html, http_code: 200 }.to_json)

      result = fetch
      assert_equal "unreachable", result[:status]
      assert_nil result[:payload]
      assert_match(/browser verification challenge/, result[:error])
      assert_equal 1, result[:fetch][:attempts].size
    end
  end

  test "does not reject normal legacy event HTML mentioning browser verification" do
    html = '<!DOCTYPE html><html lang="fr"><head><title>Concert</title></head><body><main><h1>Concert</h1><p>Samedi à 20 h</p></main><footer>Votre demande est en cours de vérification</footer></body></html>'

    request = fresh_request.to_return(
      status: 200,
      body: { html: html, http_code: 200 }.to_json
    )

    result = fetch

    assert_equal "ok", result[:status], result[:error]
    assert_equal "remote_wringer_fresh", result[:source]
    assert_equal html, result.dig(:payload, "html")
    assert_nil result[:error]

    assert_equal 1, result.dig(:fetch, :attempts).size
    assert_equal "ok", result.dig(:fetch, :attempts, 0, :status)
    assert_equal 200, result.dig(:fetch, :attempts, 0, :upstream_http_code)
    assert_requested request, times: 1
  end

  test "empty body malformed JSON and timeout never fall back to a cache listing" do
    fresh_request.to_return(body: { html: "", http_code: 200 }.to_json)
    assert_equal "body_omitted", fetch[:status]
    fresh_request.to_return(body: "not JSON")
    assert_equal "unreachable", fetch[:status]
    fresh_request.to_timeout
    assert_equal "unreachable", fetch[:status]
    assert_not_requested :get, "https://legacy.example/websites.json"
  end

  test "requires a configured legacy endpoint" do
    @endpoint.legacy_lookup_base_url = nil
    assert_equal "missing_config", fetch[:status]
  end

  private

  def fresh_request
    stub_request(:get, "https://legacy.example/websites/wring.json").with(query: { uri: @url, force_scrape: "true" })
  end

  def fetch(**options)
    Distillator::FreshWringerSnapshot.call(uri: @url, wringer_endpoint: @endpoint, **options)
  end
end
