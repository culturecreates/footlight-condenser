require "test_helper"

class Health::DeliveryIntervalsTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  def record_delivery_message(body, at:, artifact: @site.seedurl)
    Message.create!(artifact: artifact, message: body, created_at: at)
  end

  def record_successful_import(at)
    record_delivery_message("Artsdata import result: {:code=>204}", at: at)
  end

  test "successful imports close chronological intervals without assigning late callbacks to a dataset" do
    first = record_successful_import(3.hours.ago)
    failed = record_delivery_message("Artsdata import result: {:code=>500}", at: 2.hours.ago)
    older = @site.resource_list_refresh_runs.create!(status: "failed", updated_at: 2.hours.ago)
    second = record_successful_import(1.hour.ago)
    late = record_delivery_message("Artsdata post import SPARQLs result: {:code=>204}", at: Time.current)
    record_delivery_message("Artsdata import result: {:code=>2040}", at: Time.current)
    record_delivery_message("Artsdata import result: {:code=>204}", at: Time.current, artifact: "other")
    report = Health::DeliveryIntervals.call(website: @site)
    assert_equal [second.id.to_s, first.id.to_s], report[:intervals].pluck(:key)
    assert_equal second.created_at, report.dig(:window, :after)
    refute report[:complete_history]
    open = Health::OperationJournal.call(website: @site, window: report[:window])
    assert_includes open[:entries].pluck(:receipt_id), late.id
    refute_includes open[:entries].pluck(:receipt_id), second.id
    closed = Health::DeliveryIntervals.call(website: @site, selected: second.id.to_s)
    assert_equal [first.created_at, second.created_at], closed[:window].values_at(:after, :through)
    rows = Health::OperationJournal.call(website: @site, window: closed[:window])[:entries]
    callbacks = rows.select { |row| row[:category] == "delivery" }
    assert_equal [second.id, failed.id], callbacks.pluck(:receipt_id)
    assert_equal %w[passed failed], callbacks.map { |row| row.dig(:details, :import_outcome) }
    assert_equal [older.id], rows.select { |row| row[:category] == "discovery" }.pluck(:receipt_id)
    assert Health::DeliveryIntervals.call(website: @site, selected: failed.id.to_s)[:errors].any?
  end

  test "interval pagination uses successful receipt boundaries independent of receipt pagination and ties" do
    successes = 7.times.map { |i| record_successful_import((i + 1).hours.ago) }
    duplicate = record_successful_import(successes.first.created_at)
    report = Health::DeliveryIntervals.call(website: @site)
    assert_equal 5, report[:intervals].size
    assert_equal 2, report[:intervals].first[:import_message_count]
    assert_equal [duplicate.id, successes.first.id], report[:intervals].first[:import_message_ids]
    assert_equal successes[4].id.to_s, report[:next_before]
    older = Health::DeliveryIntervals.call(website: @site, before: report[:next_before])
    assert_equal successes.last(2).map { |row| row.id.to_s }, older[:intervals].pluck(:key)
    assert_equal successes[5].id.to_s, older.dig(:selected, :key)
    assert_nil older[:next_before]
    assert_nil older[:intervals].last[:after]
    assert Health::DeliveryIntervals.call(website: @site, before: "bad")[:errors].any?
  end

  test "raw receipt filters and cursor remain bounded by the selected interval" do
    first = record_successful_import(3.hours.ago)
    old = @site.resource_list_refresh_runs.create!(status: "failed", updated_at: 4.hours.ago)
    inside = 3.times.map { |i| @site.resource_list_refresh_runs.create!(status: "failed", updated_at: (100 + i).minutes.ago) }
    boundary = record_successful_import(1.hour.ago)
    @site.resource_list_refresh_runs.create!(status: "failed", updated_at: 30.minutes.ago)
    window = Health::DeliveryIntervals.call(website: @site, selected: boundary.id.to_s)[:window]
    filters = { category: "discovery", status: "attention", sort: "at", direction: "asc" }
    one = Health::OperationJournal.call(website: @site, window: window, filters: filters, limit: 2)
    two = Health::OperationJournal.call(website: @site, window: window, filters: filters.merge(before: one[:next_before]), limit: 2)
    assert_equal inside.reverse.map(&:id), (one[:entries] + two[:entries]).pluck(:receipt_id)
    assert_nil two[:next_before]
    refute_includes (one[:entries] + two[:entries]).pluck(:receipt_id), old.id
    assert_equal first.created_at, window[:after]
  end
end
