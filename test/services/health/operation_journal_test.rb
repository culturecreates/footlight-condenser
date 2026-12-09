require "test_helper"

class Health::OperationJournalTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  test "discovery failure and subsequent import retain distinct receipts and explicit counts" do
    failed = @site.resource_list_refresh_runs.create!(status: "failed", completed_at: 2.hours.ago,
      updated_at: 2.hours.ago, error_message: "private source failure")
    imported = @site.resource_list_refresh_runs.create!(status: "imported", completed_at: 1.hour.ago,
      updated_at: 1.hour.ago, details: { created_webpage_ids: [1, 2], acquired_webpage_ids: [1, 2, 3], excluded_urls: [] })
    report = Health::OperationJournal.call(website: @site)
    assert_equal [imported.id, failed.id], report[:entries].pluck(:receipt_id)
    assert_equal %w[imported failed], report[:entries].pluck(:status)
    assert_equal [2, 3, 0], report[:entries].first[:details].values_at(:created_page_entries, :acquired_page_entries, :excluded_url_entries)
    assert_nil report[:entries].last.dig(:details, :created_page_entries)
    refute report[:complete_history]
    refute_includes report.to_json, "private source failure"
  end

  test "journal keeps diagnostics and dry runs distinct from ordinary operations" do
    page = health_event(1)
    @site.transition_runs.create!(requested_at: Time.current, status: "completed",
      completed_at: Time.current, configuration_digest: "test", check_options: { include_retired: true })
    @site.event_lifecycle_runs.create!(mode: "dry_run", status: "completed", configuration_digest: "test", reference_time: Time.current)
    HealthDiagnosticRun.create!(website: @site, configuration_digest: "test", status: "completed")
    HealthDiagnosticRun.create!(website: @site, webpage: page, configuration_digest: "test", status: "completed")
    rows = Health::OperationJournal.call(website: @site)[:entries]
    assert_equal 3, rows.size
    assert_equal true, rows.find { |r| r[:category] == "transition_diagnostic" }.dig(:details, :historical_audit)
    assert_equal "dry_run", rows.find { |r| r[:category] == "lifecycle" }.dig(:details, :mode)
    assert_equal 1, rows.count { |r| r[:category] == "saved_diagnostic" }
  end

  test "incidents are consolidated and delivery is scoped without copying messages" do
    MonitoringIssue.create!(fingerprint: "journal-block", seedurl: @site.seedurl, message: "private detail",
      kind: "blocked_fetch", first_seen_at: 3.days.ago, last_seen_at: 1.day.ago, resolved_at: Time.current, occurrences: 20)
    Message.create!(artifact: @site.seedurl, message: "DataID created: private identifier")
    Message.create!(artifact: "different-site", message: "DataID created: different")
    Message.create!(artifact: @site.seedurl, message: "Unrelated message")
    rows = Health::OperationJournal.call(website: @site)[:entries]
    assert_equal 2, rows.size
    incident = rows.find { |r| r[:category] == "incident" }
    assert_equal "resolved", incident[:status]
    assert_equal 20, incident.dig(:details, :occurrences)
    assert_equal "dataset_registration", rows.find { |r| r[:category] == "delivery" }.dig(:details, :stage)
    refute_includes rows.to_json, "private"
  end

  test "bounded merge retains most recent entries across categories with stable ordering" do
    3.times { |i| @site.resource_list_refresh_runs.create!(status: "failed", updated_at: (i + 1).hours.ago) }
    rollout = @site.rollout_events.create!(from_mode: "legacy", to_mode: "shadow")
    report = Health::OperationJournal.call(website: @site, limit: 2)
    assert_equal 2, report[:entries].size
    assert_equal rollout.id, report[:entries].first[:receipt_id]
    assert_equal "rollout", report[:entries].first[:category]
    assert_equal true, report[:truncated]
    assert_equal report, Health::OperationJournal.call(website: @site, limit: 2)
    assert_raises(ArgumentError) { Health::OperationJournal.call(website: @site, limit: 101) }
  end
end
