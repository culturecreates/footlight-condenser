# frozen_string_literal: true

require "test_helper"
require "net/http"

class Distillator::WringerEvidenceClientTest < ActiveSupport::TestCase
  self.fixture_table_names = []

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

  def http_response(data, status: 200)
    response = status == 200 ? Net::HTTPOK.new("1.1", "200", "OK") :
      Net::HTTPServiceUnavailable.new("1.1", status.to_s, "Unavailable")
    response.instance_variable_set(:@read, true)
    response.body = JSON.generate(data)
    response
  end

  def stub_http(*responses)
    requests = []
    connection = Object.new
    connection.define_singleton_method(:request) do |request|
      requests << request
      responses.fetch(requests.length - 1)
    end
    Net::HTTP.stubs(:start).yields(connection).returns(*responses)
    requests
  end

  def client
    Distillator::WringerEvidenceClient.new(base_url: "https://wringer.example")
  end

  test "reuses configured Wringer cache and preserves stored successful refresh" do
    response = payload
    requests = stub_http(http_response(response))
    found = client.lookup(keys: [key], max_age_days: 21)
    assert_equal "<html>publisher evidence</html>", found.dig(:row, "html")
    assert_equal response["successful_refresh"], found.dig(:row, "successful_refresh")
    assert_equal "normalized", found.fetch(:key).kind
    assert_equal "wringer_http", found.dig(:provenance, :service)
    assert_equal false, found.dig(:provenance, :fetched_by_wringer)
    assert_equal 1, requests.length
    assert_equal "/websites/wring.json", requests.first.uri.path
    query = URI.decode_www_form(requests.first.uri.query).to_h
    assert_equal URL, query["uri"]
    assert_equal "504", query["force_scrape_every_hrs"]
    refute query.key?("force_scrape")
  end

  test "refreshes stale last-good HTML despite a recent failed attempt" do
    stale = payload(observed: 35.days.ago)
    fresh = payload(observed: Time.current, fetched: true)
    requests = stub_http(http_response(stale), http_response(fresh))
    found = client.lookup(keys: [key], max_age_days: 21)
    assert_equal fresh["successful_refresh"], found.dig(:row, "successful_refresh")
    assert_equal true, found.dig(:provenance, :fetched_by_wringer)
    assert_equal 2, requests.length
    assert_equal "true", URI.decode_www_form(requests.last.uri.query).to_h["force_scrape"]
  end

  test "Wringer cache records without a success timestamp trigger one real refresh" do
    missing = payload.merge("successful_refresh" => nil)
    observed = payload(observed: Time.current, fetched: true)
    requests = stub_http(http_response(missing), http_response(observed))
    found = client.lookup(keys: [key], max_age_days: 21)
    assert_equal observed["successful_refresh"], found.dig(:row, "successful_refresh")
    assert_equal 2, requests.length
  end

  test "retains real HTTP status and final URL for a redirected live fetch" do
    redirected = payload(fetched: true, final_url: "https://example.org/other", code: 200)
    stub_http(http_response(redirected))
    found = client.lookup(keys: [key], max_age_days: 21)
    assert_equal "https://example.org/other", found.dig(:row, "final_url")
    assert_equal 200, found.dig(:row, "http_response_code")
    assert_equal true, found.dig(:provenance, :fetched_by_wringer)
  end

  test "uses an explicit legacy cache key for percent-encoded ligatures" do
    url = "https://example.org/c%C5%93ur"
    normalized = key(url)
    legacy = Distillator::WringerUrlKey.legacy(url)
    alternative = Distillator::CachedDocumentResolver::Key.new(kind: "legacy",
      uri_key: legacy.uri_key, normalized_url: legacy.normalized_url)
    record = payload(url: url).merge("uri" => legacy.uri_key)
    stub_http(http_response(record))
    found = client.lookup(keys: [normalized, alternative], max_age_days: 21)
    assert_equal "legacy", found.fetch(:key).kind
  end

  test "rejects a mismatched URI or an old Wringer response without persisted timestamps" do
    stub_http(http_response(payload.merge("uri" => "wrong-key")))
    assert_raises(Distillator::WringerEvidenceClient::Unavailable) { client.lookup(keys: [key], max_age_days: 21) }

    old_response = payload.except("successful_refresh")
    stub_http(http_response(old_response))
    assert_raises(Distillator::WringerEvidenceClient::Unavailable) { client.lookup(keys: [key], max_age_days: 21) }
  end

  test "unconfigured endpoint never tries a default database or HTTP host" do
    Net::HTTP.expects(:start).never
    assert_nil Distillator::WringerEvidenceClient.new(base_url: nil).lookup(keys: [key])
  end
end
