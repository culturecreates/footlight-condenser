# frozen_string_literal: true

require "test_helper"
require "net/http"

class Distillator::WringerEvidenceClientTest < ActiveSupport::TestCase
  include WebMock::API
  self.fixture_table_names = []

  setup { WebMock.reset! }

  URL = "https://example.org/events/saved"

  def key(url = URL)
    Distillator::CachedDocumentResolver::Key.new(kind: "normalized",
      uri_key: Distillator::WringerUrlKey.call(url).uri_key, normalized_url: url)
  end

  def payload(url: URL, observed: 1.day.ago, fetched: false, code: 200, final_url: nil)
    { "id" => 84, "uri" => Distillator::WringerUrlKey.call(url).uri_key,
      "html" => "<html>publisher evidence</html>", "http_code" => code,
      "successful_refresh" => observed.utc.iso8601(6), "scrape_date" => observed.utc.iso8601(6),
      "fetched" => fetched, "final_url" => final_url }
  end

  def stub_wringer_response(data, url: URL, force: false)
    query = { uri: url, force_scrape_every_hrs: "504" }
    query[:force_scrape] = "true" if force
    stub_request(:get, "https://wringer.example/websites/wring.json").with(query: query)
      .to_return(status: 200, body: data.to_json, headers: { "Content-Type" => "application/json" })
  end

  def client
    Distillator::WringerEvidenceClient.new(base_url: "https://wringer.example")
  end

  test "reuses configured Wringer cache and preserves stored successful refresh" do
    response = payload
    request = stub_wringer_response(response)
    found = client.lookup(keys: [key], max_age_days: 21)
    assert_equal "<html>publisher evidence</html>", found.dig(:row, "html")
    assert_equal response["successful_refresh"], found.dig(:row, "successful_refresh")
    assert_equal "normalized", found.fetch(:key).kind
    assert_equal "wringer_http", found.dig(:provenance, :service)
    assert_equal false, found.dig(:provenance, :fetched_by_wringer)
    assert_requested request, times: 1
  end

  test "refreshes stale last-good HTML despite a recent failed attempt" do
    stale = payload(observed: 35.days.ago)
    fresh = payload(observed: Time.current, fetched: true)
    cached_request = stub_wringer_response(stale)
    forced_request = stub_wringer_response(fresh, force: true)
    found = client.lookup(keys: [key], max_age_days: 21)
    assert_equal fresh["successful_refresh"], found.dig(:row, "successful_refresh")
    assert_equal true, found.dig(:provenance, :fetched_by_wringer)
    assert_requested cached_request, times: 1
    assert_requested forced_request, times: 1
  end

  test "Wringer cache records without a success timestamp trigger one real refresh" do
    missing = payload.merge("successful_refresh" => nil)
    observed = payload(observed: Time.current, fetched: true)
    cached_request = stub_wringer_response(missing)
    forced_request = stub_wringer_response(observed, force: true)
    found = client.lookup(keys: [key], max_age_days: 21)
    assert_equal observed["successful_refresh"], found.dig(:row, "successful_refresh")
    assert_requested cached_request, times: 1
    assert_requested forced_request, times: 1
  end

  test "retains real HTTP status and final URL for a redirected live fetch" do
    redirected = payload(fetched: true, final_url: "https://example.org/other", code: 200)
    request = stub_wringer_response(redirected)
    found = client.lookup(keys: [key], max_age_days: 21)
    assert_equal "https://example.org/other", found.dig(:row, "final_url")
    assert_equal 200, found.dig(:row, "http_response_code")
    assert_equal true, found.dig(:provenance, :fetched_by_wringer)
    assert_requested request, times: 1
  end

  test "uses an explicit legacy cache key for percent-encoded ligatures" do
    url = "https://example.org/c%C5%93ur"
    normalized = key(url)
    legacy = Distillator::WringerUrlKey.legacy(url)
    alternative = Distillator::CachedDocumentResolver::Key.new(kind: "legacy",
      uri_key: legacy.uri_key, normalized_url: legacy.normalized_url)
    record = payload(url: url).merge("uri" => legacy.uri_key)
    request = stub_wringer_response(record, url: url)
    found = client.lookup(keys: [normalized, alternative], max_age_days: 21)
    assert_equal "legacy", found.fetch(:key).kind
    assert_requested request, times: 1
  end

  test "rejects a mismatched URI or an old Wringer response without persisted timestamps" do
    wrong_key_request = stub_wringer_response(payload.merge("uri" => "wrong-key"))
    assert_raises(Distillator::WringerEvidenceClient::Unavailable) { client.lookup(keys: [key], max_age_days: 21) }
    assert_requested wrong_key_request, times: 1

    old_response = payload.except("successful_refresh")
    missing_timestamp_request = stub_wringer_response(old_response)
    assert_raises(Distillator::WringerEvidenceClient::Unavailable) { client.lookup(keys: [key], max_age_days: 21) }
    assert_requested missing_timestamp_request, times: 1
  end

  test "unconfigured endpoint never tries a default database or HTTP host" do
    Net::HTTP.expects(:start).never
    assert_nil Distillator::WringerEvidenceClient.new(base_url: nil).lookup(keys: [key])
  end
end
