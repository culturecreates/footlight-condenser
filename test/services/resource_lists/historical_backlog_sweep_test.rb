# frozen_string_literal: true

require "test_helper"

class ResourceLists::HistoricalBacklogSweepTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []

  setup do
    build_health_site
    @site.update_columns(seedurl: "placedesarts-com", exclude_past_events: true)
    @listed = health_event(1)
    @old = health_event(2, dates: false)
    @unknown = health_event(3, dates: false)
    @future = health_event(4)
    @run = health_inventory([@listed.url])
  end

  teardown { travel_back }

  def mock_probe(observations)
    calls = []
    probe = Object.new
    probe.define_singleton_method(:call) do |website:, candidate:|
      calls << candidate.discovered_url
      observations.fetch(candidate.discovered_url)
    end
    [probe, calls]
  end

  def observation(status: "undated", dates: [], past: false)
    ResourceLists::EventDatesProbe::Result.new(status: status, dates: dates,
      evidence: past ? { past_event: { kind: "site_past_event_marker" } } : {})
  end

  test "default backlog classification uses cached evidence, never live fetching" do
    ResourceLists::CachedEventDatesProbe.expects(:call).once.with do |website:, candidate:|
      website == @site && candidate.discovered_url == @old.url
    end.returns(observation(past: true))
    ResourceLists::EventDatesProbe.expects(:call).never
    Distillator::FetchService.expects(:fetch_result).never

    result = ResourceLists::HistoricalBacklogSweep.call(website: @site, run: @run, limit: 1)
    assert_equal 1, result.archived
  end

  test "bounded sweeps archive confirmed old but retain unverified and current webpages without changing importer evidence" do
    original_uri = @old.rdf_uri
    probe, calls = mock_probe(@old.url => observation(past: true), @unknown.url => observation,
      @future.url => observation(past: true))
    assert_no_difference("ResourceListDateEvidence.count") do
      first = ResourceLists::HistoricalBacklogSweep.call(website: @site, run: @run, probe: probe, limit: 1)
      assert_equal [1, 1, 0, 0, 2], first.to_h.values_at(:examined, :archived, :unverified, :failed, :remaining)
      assert @old.reload.archive_date.past?
      assert_equal original_uri, @old.rdf_uri
      assert @listed.reload.archive_date.future?
      assert_equal 1, @site.resource_list_exclusions.count
      assert_equal "archived", @site.resource_list_historical_checks.find_by!(webpage: @old).status

      second = ResourceLists::HistoricalBacklogSweep.call(website: @site, run: @run, probe: probe, limit: 1)
      assert_equal [1, 0, 1, 0, 1], second.to_h.values_at(:examined, :archived, :unverified, :failed, :remaining)
      assert @unknown.reload.archive_date.future?
      assert_not @site.resource_list_exclusions.exists?(url: @unknown.url)

      third = ResourceLists::HistoricalBacklogSweep.call(website: @site, run: @run, probe: probe, limit: 1)
      assert_equal [1, 0, 1, 0, 0], third.to_h.values_at(:examined, :archived, :unverified, :failed, :remaining)
      assert @future.reload.archive_date.future?
    end
    assert_equal [@old.url, @unknown.url, @future.url], calls
    assert_equal 3, @site.resource_list_historical_checks.count
    assert_equal 1, @site.resource_list_exclusions.count
    assert_equal 1, @run.reload.details.dig("historical_backlog", "examined")
  end

  test "an explicit retry recovers a policy-archived unlisted page on verified future Dates" do
    original_uri = @old.rdf_uri
    original_statements = @old.statements.order(:id).pluck(:id, :cache)
    first_probe, = mock_probe(@old.url => observation(past: true))
    first = ResourceLists::HistoricalBacklogSweep.call(website: @site, run: @run, probe: first_probe, limit: 1)
    assert_equal 1, first.archived
    assert @old.reload.archive_date.past?
    receipt = @site.resource_list_exclusions.find_by!(url: @old.url)
    check = @site.resource_list_historical_checks.find_by!(webpage: @old)

    receipt.update!(retry_at: Time.current)
    check.update!(evidence: check.evidence.merge("retry_requested_at" => Time.current.iso8601(6)))
    recheck, calls = mock_probe(@old.url => observation(status: "dated", dates: ["2027-03-01"]))
    RefreshWebpageJob.expects(:perform_later).once.with(@old.id).returns(Object.new)
    result = ResourceLists::HistoricalBacklogSweep.call(website: @site, run: @run, probe: recheck, limit: 1)
    assert_equal 1, result.examined
    assert_equal [@old.url], calls
    assert @old.reload.archive_date.future?
    assert_equal original_uri, @old.rdf_uri
    assert_equal original_statements, @old.statements.order(:id).pluck(:id, :cache)
    assert_not @site.resource_list_exclusions.exists?(url: @old.url)
    assert_equal "unverified", check.reload.status
    assert_equal true, check.evidence["recovered_future_dates"]
    assert_nil check.evidence["retry_requested_at"]
    assert_empty @site.resource_list_date_evidences
  end

  test "an expired seven-day policy receipt can recover an unlisted page on a later complete capture" do
    initial, = mock_probe(@old.url => observation(past: true))
    ResourceLists::HistoricalBacklogSweep.call(website: @site, run: @run, probe: initial, limit: 1)
    assert @old.reload.archive_date.past?
    travel 8.days
    current_run = health_inventory([@listed.url])
    refreshed_probe, calls = mock_probe(@old.url => observation(status: "dated", dates: ["2027-03-01"]),
      @unknown.url => observation, @future.url => observation)
    RefreshWebpageJob.expects(:perform_later).once.with(@old.id).returns(Object.new)
    ResourceLists::HistoricalBacklogSweep.call(website: @site, run: current_run, probe: refreshed_probe, limit: 3)
    assert_includes calls, @old.url
    assert @old.reload.archive_date.future?
    assert_not @site.resource_list_exclusions.exists?(url: @old.url)
  end

  test "ordinary archived pages are never swept without a policy exclusion receipt" do
    unrelated = health_event(5, dates: false)
    unrelated.update!(archive_date: 1.day.ago)
    probe, calls = mock_probe(@old.url => observation, @unknown.url => observation,
      @future.url => observation)
    result = ResourceLists::HistoricalBacklogSweep.call(website: @site, run: @run, probe: probe)
    assert_equal 3, result.examined
    assert_equal [@old.url, @unknown.url, @future.url], calls
    assert unrelated.reload.archive_date.past?
    assert_not @site.resource_list_exclusions.exists?(url: unrelated.url)
  end

  test "an inconclusive recheck retains the archived policy page without falsely reviving it" do
    first_probe, = mock_probe(@old.url => observation(past: true))
    ResourceLists::HistoricalBacklogSweep.call(website: @site, run: @run, probe: first_probe, limit: 1)
    receipt = @site.resource_list_exclusions.find_by!(url: @old.url)
    check = @site.resource_list_historical_checks.find_by!(webpage: @old)
    receipt.update!(retry_at: Time.current)
    check.update!(evidence: check.evidence.merge("retry_requested_at" => Time.current.iso8601(6)))
    probe, calls = mock_probe(@old.url => observation)
    result = ResourceLists::HistoricalBacklogSweep.call(website: @site, run: @run, probe: probe, limit: 1)
    assert_equal 1, result.unverified
    assert_equal [@old.url], calls
    assert @old.reload.archive_date.past?
    assert @site.resource_list_exclusions.exists?(url: @old.url)
    assert_equal "unverified", check.reload.status
    assert_nil check.evidence["retry_requested_at"]
  end

  test "a future Date on a bilingual sibling prevents historical backlog archiving" do
    @old.update!(rdf_uri: @future.rdf_uri)
    probe, calls = mock_probe(@old.url => observation(past: true))
    result = ResourceLists::HistoricalBacklogSweep.call(website: @site, run: @run, probe: probe, limit: 1)
    assert_equal 0, result.archived
    assert_equal 1, result.unverified
    assert @old.reload.archive_date.future?
    assert @future.reload.archive_date.future?
    assert_empty @site.resource_list_exclusions
    assert_equal [@old.url], calls
  end

  test "a bilingual identity with one language still listed cannot be partially archived" do
    @old.update!(rdf_uri: @listed.rdf_uri)
    probe, calls = mock_probe(@old.url => observation(past: true))
    result = ResourceLists::HistoricalBacklogSweep.call(website: @site, run: @run, probe: probe, limit: 1)
    assert_equal 0, result.archived
    assert_equal 1, result.unverified
    assert @old.reload.archive_date.future?
    assert @listed.reload.archive_date.future?
    assert_empty @site.resource_list_exclusions
    assert_equal [@old.url], calls
  end

  test "a stale refresh or disabled exclusion cannot archive old webpages" do
    probe, calls = mock_probe(@old.url => observation(past: true))
    @site.update_column(:exclude_past_events, false)
    assert_nil ResourceLists::HistoricalBacklogSweep.call(website: @site, run: @run, probe: probe)
    @site.update_column(:exclude_past_events, true)
    @site.resource_list_refresh_runs.create!(status: "imported", completed_at: Time.current)
    assert_nil ResourceLists::HistoricalBacklogSweep.call(website: @site, run: @run, probe: probe)
    assert_empty calls
    assert @old.reload.archive_date.future?
    assert_empty @site.resource_list_exclusions
  end

  test "a failed historical probe is isolated from ordinary Date evidence" do
    probe = Object.new
    probe.define_singleton_method(:call) { |**_| raise "network timeout" }
    result = ResourceLists::HistoricalBacklogSweep.call(website: @site, run: @run, probe: probe, limit: 1)
    assert_equal 1, result.failed
    assert_equal "unavailable", @site.resource_list_historical_checks.find_by!(webpage: @old).status
    assert @old.reload.archive_date.future?
    assert_empty @site.resource_list_exclusions
    assert_empty @site.resource_list_date_evidences
  end

  test "incomplete or corrupted source evidence cannot authorize historical sweep" do
    probe, calls = mock_probe(@old.url => observation(past: true))
    @run.update!(details: @run.details.deep_merge("snapshot" => { "status" => "incomplete" }))
    assert_nil ResourceLists::HistoricalBacklogSweep.call(website: @site, run: @run, probe: probe)
    assert_empty calls
  end
end
