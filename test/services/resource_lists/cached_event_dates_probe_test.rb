# frozen_string_literal: true

require "test_helper"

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

  def cached(html)
    Struct.new(:id, :successful_refresh, :body, :html, :final_url).new(
      123, 1.day.ago, html, html, @url)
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
end
