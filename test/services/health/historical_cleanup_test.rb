# frozen_string_literal: true

require "test_helper"

class Health::HistoricalCleanupTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []

  setup do
    build_health_site
    @site.update_columns(seedurl: "placedesarts-com", exclude_past_events: true)
  end
  teardown { travel_back }

  test "initial discovery is actionable only when no schedule is configured" do
    assert_equal "neutral", Health::HistoricalCleanup.call(website: @site)[:state]
    @site.update_columns(schedule_every_days: nil, schedule_time: nil, last_refresh: nil)
    info = Health::HistoricalCleanup.call(website: @site)
    assert_equal "caution", info[:state]
    assert_match(/verified discovery is needed/, info[:headline])
  end

  test "scheduled continuation reports recorded progress without treating unresolved pages as excluded" do
    run = health_inventory([])
    run.update!(details: run.details.merge("excluded_urls" => ["https://example.org/old"],
      "historical_backlog" => { "archived" => 12, "remaining" => 40 },
      "historical_backlog_progress" => { "status" => "scheduled", "batch" => 2,
        "archived" => 62, "remaining_eligible" => 150 }))
    state = Health::HistoricalCleanup.call(website: @site)
    assert_equal ["good", 1, 62, 150], state.values_at(:state, :excluded_from_latest_import,
      :archived_since_import, :remaining_eligible)
    assert_match(/No action required/, state[:headline])
  end

  test "overdue automatic continuation asks for worker inspection rather than another refresh" do
    run = health_inventory([])
    run.update!(details: run.details.merge("historical_backlog_progress" => {
      "status" => "scheduled", "batch" => 1, "archived" => 8,
      "remaining_eligible" => 120, "next_batch_at" => 3.hours.ago.iso8601(6) }))
    result = Health::HistoricalCleanup.call(website: @site)
    assert_equal "caution", result[:state]
    assert_match(/worker/, result[:headline])
    assert_match(/another XML refresh will not resolve/, result[:detail])
  end

  test "a failed latest refresh is actionable but never erases previous evidence" do
    run = health_inventory([])
    @site.resource_list_refresh_runs.create!(status: "failed", completed_at: Time.current)
    result = Health::HistoricalCleanup.call(website: @site)
    assert_equal "caution", result[:state]
    assert_match(/failed discovery/, result[:headline])
    assert_equal run.id, @site.resource_list_refresh_runs.where(status: "imported").last.id
  end

  test "a failed attempt under old settings does not mask the need for first discovery" do
    @site.update_columns(schedule_every_days: nil, schedule_time: nil, last_refresh: nil)
    @site.resource_list_refresh_runs.create!(status: "failed", completed_at: Time.current,
      details: { "snapshot" => { "configuration_digest" => "old" } })
    ResourceLists::DiscoveryConfiguration.stubs(:digest).with(@site).returns("new")

    result = Health::HistoricalCleanup.call(website: @site)
    assert_equal "caution", result[:state]
    assert_equal "A verified discovery is needed", result[:headline]
    assert_equal 0, result[:confirmed_receipts]
  end

  test "a queued sweep becomes actionable only if the recorded queue exceeds the review threshold" do
    run = health_inventory([])
    run.update!(details: run.details.merge("historical_backlog_queued_at" => Time.current.iso8601(6)))
    assert_equal "neutral", Health::HistoricalCleanup.call(website: @site)[:state]
    run.update!(details: run.details.merge("historical_backlog_queued_at" => 3.hours.ago.iso8601(6)))
    state = Health::HistoricalCleanup.call(website: @site)
    assert_equal "caution", state[:state]
    assert_match(/worker/, state[:headline])
  end

  test "exclusion disabled or unsupported Website has no historical maintenance status" do
    @site.update_column(:exclude_past_events, false)
    assert_nil Health::HistoricalCleanup.call(website: @site)
    @site.update_columns(seedurl: "different-site", exclude_past_events: true)
    assert_nil Health::HistoricalCleanup.call(website: @site)
  end
end
