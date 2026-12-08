# frozen_string_literal: true

require "test_helper"
require "socket"

class ResourceLists::CachedEventDatesProbeTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @website = Website.create!(name: "Cached PdA", seedurl: "placedesarts-com",
      default_language: "en", graph_name: "https://example.org/cached-pda")
    event_class = RdfsClass.find_or_create_by!(name: "Event")
    property = Property.create!(label: "Dates", uri: "http://schema.org/startDate",
      rdfs_class: event_class, value_datatype: "xsd:dateTime")
    @source = @website.sources.create!(property: property, selected: true, language: "",
      algorithm_value: "xpath=//time/@datetime")
    @url = "https://example.org/en/event"
    @candidate = ResourceLists::DiscoverySnapshot::Candidate.new(language: "en",
      discovered_url: @url, fetch_url: @url, identity_url: nil,
      proposed_rdf_uri: "footlight:cached_event", context: {}, observations: [])
  end

  def cached(html, status: 200, observed: 1.day.ago)
    Struct.new(:id, :successful_refresh, :body, :html, :final_url, :scrape_date, :http_response_code).new(
      123, observed, html, html, @url, observed, status)
  end

  def probe
    ResourceLists::CachedEventDatesProbe.call(website: @website, candidate: @candidate)
  end

  test "cached HTML yields Dates and publisher past evidence without any network or cache writes" do
    html = '<html><time datetime="2026-11-01T20:00:00-05:00"></time><div class="info__wrapper"><span data-tag="past_event"></span></div></html>'
    Distillator::FetchCache.stubs(:find_by).returns(cached(html))
    Distillator::FetchService.expects(:fetch_result).never
    Distillator::FetchCache.expects(:create!).never
    assert_no_difference ["Webpage.count", "Statement.count"] do
      result = probe
      assert_equal "dated", result.status
      assert_equal ["2026-11-01T20:00:00-05:00"], result.dates
      assert_equal "site_past_event_marker", result.evidence.dig(:past_event, :kind)
      assert_equal "cached", result.evidence.dig(:fetch, :usage)
      assert ResourceLists::HistoricalExclusion.confirmed_past?(result, today: Date.new(2026, 12, 7))
    end
  end

  test "cache miss fails closed without attempting an HTTP request" do
    Distillator::FetchCache.stubs(:find_by).returns(nil)
    disabled = mock("unconfigured Wringer endpoint")
    disabled.expects(:enabled?).returns(false)
    disabled.expects(:lookup).never
    Distillator::WringerEvidenceClient.stubs(:new).returns(disabled)
    Distillator::FetchService.expects(:fetch_result).never
    assert_raises(ResourceLists::CachedEventDatesProbe::Invalid) { probe }
  end

  test "unsupported network-capable DSL steps fail before cache lookup" do
    @source.update!(algorithm_value: 'url="https://example.org/en/event";xpath=//time/@datetime')
    Distillator::FetchCache.expects(:find_by).never
    Distillator::FetchService.expects(:fetch_result).never
    assert_raises(ResourceLists::CachedEventDatesProbe::Invalid) { probe }
  end

  test "an undated page without a past marker is not historically excluded" do
    Distillator::FetchCache.stubs(:find_by).returns(cached("<html><p>No Dates</p></html>"))
    Distillator::FetchService.expects(:fetch_result).never
    result = probe
    assert_equal "undated", result.status
    refute ResourceLists::HistoricalExclusion.confirmed_past?(result)
  end

  test "network-capable Ruby DSL is refused before execution" do
    @source.update!(algorithm_value: 'ruby=HTTParty.get("https://example.org")')
    Distillator::FetchCache.expects(:find_by).never
    assert_raises(ResourceLists::CachedEventDatesProbe::Invalid) { probe }
  end

  test "stale cache is held with its original observation timestamp rather than refreshed" do
    html = '<html><div class="info__wrapper"><span data-tag="past_event"></span></div></html>'
    observed = 22.days.ago
    Distillator::FetchCache.stubs(:find_by).returns(cached(html, observed: observed))
    Distillator::FetchService.expects(:fetch_result).never
    EventLifecycle::SavedDocumentEvaluator.expects(:call).never
    error = assert_raises(ResourceLists::CachedEventDatesProbe::Invalid) { probe }
    assert_match(/stale/, error.message)
    assert_equal observed.iso8601(6), error.evidence.dig(:fetch, :source_fetched_at)
    assert_equal Digest::SHA256.hexdigest(html), error.evidence.dig(:fetch, :fingerprint)
  end

  test "a fresh Wringer observation after batch start is usable only in live mode" do
    html = '<html><div class="info__wrapper"><span data-tag="past_event"></span></div></html>'
    observed = Time.current
    started = 5.minutes.ago
    document = Distillator::CachedDocumentResolver::Document.new(id: 77, body: nil, html: html,
      successful_refresh: observed, scrape_date: observed, http_response_code: 200,
      final_url: nil, uri_key: Distillator::WringerUrlKey.call(@url).uri_key,
      provenance: { provider: "wringer", fetched_by_wringer: true })
    Distillator::CachedDocumentResolver.stubs(:call).returns(document)

    live = ResourceLists::CachedEventDatesProbe.call(website: @website, candidate: @candidate,
      as_of: started, allow_new_observations: true)
    assert_equal "exclude", live.evidence.dig(:lifecycle, :decision)
    assert_equal observed.iso8601(6), live.evidence[:reference_time]

    error = assert_raises(ResourceLists::CachedEventDatesProbe::Invalid) do
      ResourceLists::CachedEventDatesProbe.call(website: @website, candidate: @candidate,
        as_of: started, allow_new_observations: false)
    end
    assert_match(/newer than the reference/, error.message)
  end

  test "retained successful HTML with a latest 404 remains distinct from a successful response" do
    html = '<html><div class="info__wrapper"><span data-tag="past_event"></span></div></html>'
    row = cached(html, status: 404)
    row.body = "Latest failed attempt"
    Distillator::FetchCache.stubs(:find_by).returns(row)
    Distillator::FetchService.expects(:fetch_result).never
    error = assert_raises(ResourceLists::CachedEventDatesProbe::Invalid) { probe }
    assert_equal 404, error.evidence.dig(:fetch, :http_status)
    assert_equal Digest::SHA256.hexdigest(html), error.evidence.dig(:fetch, :fingerprint)
    assert_equal "html", error.evidence.dig(:fetch, :content_field)
    assert_equal Digest::SHA256.hexdigest(row.body), error.evidence.dig(:fetch, :latest_body_fingerprint)
    assert_equal "unverified", error.evidence.dig(:fetch, :result)
  end

  test "a frozen reference time uses the saved observation without rewriting cache freshness" do
    html = '<html><time datetime="2026-11-01T20:00:00-05:00"></time><div class="info__wrapper"><span data-tag="past_event"></span></div></html>'
    observed = 30.days.ago
    row = cached(html, observed: observed)
    Distillator::FetchCache.stubs(:find_by).returns(row)
    result = ResourceLists::CachedEventDatesProbe.call(website: @website, candidate: @candidate, as_of: observed + 1.day)
    assert_equal observed.iso8601(6), result.evidence.dig(:fetch, :source_fetched_at)
    assert_equal (observed + 1.day).iso8601(6), result.evidence[:reference_time]
    assert_equal "exclude", result.evidence.dig(:lifecycle, :decision)
    assert_equal observed, row.successful_refresh
  end

  test "positive marker with empty Dates follows explicit YAML instead of overriding a review policy" do
    html = '<html><div class="info__wrapper"><span data-tag="past_event"></span></div></html>'
    Distillator::FetchCache.stubs(:find_by).returns(cached(html))
    result = probe
    assert_equal "undated", result.status
    assert ResourceLists::HistoricalExclusion.confirmed_past?(result)
    original = EventLifecycle::Policy.for(@website)
    review_policy = EventLifecycle::Policy.new(seedurl: original.seedurl, profile: original.profile, inherited: false,
      configuration: original.configuration.merge("undated" => "hold"), markers: original.markers)
    EventLifecycle::Policy.stubs(:for).with(@website).returns(review_policy)
    held = probe
    assert_equal "hold", held.evidence.dig(:lifecycle, :decision)
    refute ResourceLists::HistoricalExclusion.confirmed_past?(held)
  end

  test "explicit Dates-only policy works without inventing a publisher marker" do
    original = EventLifecycle::Policy.for(@website)
    configured = EventLifecycle::Policy.new(seedurl: original.seedurl, profile: "dates_only", inherited: false,
      configuration: original.configuration.merge("mode" => "past_dates", "undated" => "hold"), markers: {})
    EventLifecycle::Policy.stubs(:for).with(@website).returns(configured)
    Distillator::FetchCache.stubs(:find_by).returns(cached('<html><time datetime="2026-11-01T20:00:00-05:00"></time></html>'))
    result = probe
    assert ResourceLists::HistoricalExclusion.confirmed_past?(result)
    assert_nil result.evidence[:past_event]
  end

  test "indirect Ruby network code cannot reach a real listener or become empty Dates" do
    server = TCPServer.new("127.0.0.1", 0)
    @source.update!(algorithm_value: "ruby=Object.const_get(['TCP','So','cket'].join).new('127.0.0.1',#{server.addr[1]}).write('fetch')")
    Distillator::FetchCache.stubs(:find_by).returns(cached("<html></html>"))
    assert_raises(ResourceLists::CachedEventDatesProbe::Invalid) { probe }
    assert_nil IO.select([server], nil, nil, 0)
  ensure
    server&.close
  end

  test "an unknown Website cannot acquire historical authority from a familiar marker" do
    @website.update!(seedurl: "unknown-publisher")
    Distillator::FetchCache.expects(:find_by).never
    assert_raises(ResourceLists::CachedEventDatesProbe::Invalid) { probe }
  end

  test "warm exclusion and Date receipts cannot outlive their original evidence or implementation" do
    freeze_time do
      html = '<html><time datetime="2026-11-01T20:00:00-05:00"></time><div class="info__wrapper"><span data-tag="past_event"></span></div></html>'
      Distillator::FetchCache.stubs(:find_by).returns(cached(html, observed: 20.days.ago))
      result = probe
      dates = ResourceListDateEvidence.new(configuration_digest: "receipt-config", checked_at: Time.current,
        status: result.status, dates: result.dates, evidence: result.evidence)
      exclusion = ResourceListExclusion.new(configuration_digest: "receipt-config", checked_at: Time.current,
        retry_at: 7.days.from_now, evidence: result.evidence)
      [dates, exclusion].each do |row|
        assert row.current?("receipt-config")
        refute row.current?("receipt-config", at: 2.days.from_now), "A new receipt cannot freshen an old publisher observation"
        changed = row.evidence.deep_dup
        changed.fetch("lifecycle")["implementation_digest"] = "different-source"
        row.evidence = changed
        refute row.current?("receipt-config")
      end
    end
  end

  test "Wringer HTTP fallback feeds real Dates and marker extraction without changing Distillator cache" do
    observed = Time.iso8601(1.day.ago.utc.iso8601(6))
    html = '<html><time datetime="2026-11-01T20:00:00-05:00"></time><div class="info__wrapper"><span data-tag="past_event"></span></div></html>'
    key = Distillator::WringerUrlKey.call(@url).uri_key
    reader = mock("Wringer HTTP response")
    reader.expects(:enabled?).returns(true)
    reader.expects(:lookup).with do |keys:, max_age_days:|
      max_age_days == 21 && keys.first.uri_key == key
    end.returns({ row: { "id" => 77, "uri" => key, "html" => html, "http_response_code" => 200,
      "scrape_date" => observed.iso8601(6), "successful_refresh" => observed.iso8601(6),
      "final_url" => nil }, key: Distillator::CachedDocumentResolver::Key.new(kind: "normalized",
      uri_key: key, normalized_url: @url), provenance: { service: "wringer_http", fetched_by_wringer: false } })
    Distillator::FetchCache.stubs(:find_by).returns(nil)
    Distillator::WringerEvidenceClient.stubs(:new).returns(reader)
    Distillator::FetchService.expects(:fetch_result).never
    assert_no_difference ["Distillator::FetchCache.count", "Statement.count", "Webpage.count"] do
      result = probe
      assert_equal ["2026-11-01T20:00:00-05:00"], result.dates
      assert_equal "wringer", result.evidence.dig(:fetch, :provider)
      assert_equal 77, result.evidence.dig(:fetch, :provider_record_id)
      assert_equal 200, result.evidence.dig(:fetch, :http_status)
      assert_equal observed, Time.iso8601(result.evidence.dig(:fetch, :source_fetched_at))
      assert_equal Digest::SHA256.hexdigest(html), result.evidence.dig(:fetch, :fingerprint)
      assert_nil result.evidence.dig(:fetch, :final_url)
      assert ResourceLists::HistoricalExclusion.confirmed_past?(result)
    end
  end
end
