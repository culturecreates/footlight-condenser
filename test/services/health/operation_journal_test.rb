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
    assert_equal 3, rows.size
    incident = rows.find { |r| r[:category] == "incident" }
    assert_equal "resolved", incident[:status]
    assert_equal 20, incident.dig(:details, :occurrences)
    assert_equal %w[dataset_registration unclassified], rows.select { |r| r[:category] == "delivery" }.map { |r| r.dig(:details, :stage) }.sort
    refute_includes rows.to_json, "Unrelated message"
    refute_includes rows.to_json, "private"
  end

  test "recorded discovery counts distinguish empty capture from missing evidence" do
    digest = "a" * 64
    empty = @site.resource_list_refresh_runs.create!(status: "imported",
      details: { snapshot: { configuration_digest: digest, status: "no_event_discovery", candidates: [] } })
    missing = @site.resource_list_refresh_runs.create!(status: "failed")
    report = Health::OperationJournal.call(website: @site)
    first = report[:entries].find { |row| row[:receipt_id] == empty.id }
    second = report[:entries].find { |row| row[:receipt_id] == missing.id }
    assert_equal ["no_event_discovery", 0], first[:details].values_at(:capture_state, :captured_candidate_entries)
    assert_equal({ kind: "discovery_configuration", digest: digest }, first[:configuration])
    assert_nil second[:details][:captured_candidate_entries]
    assert_nil second[:configuration]
  end

  test "discovery journal projects prepared Source evidence without copying the manifest" do
    run = @site.resource_list_refresh_runs.create!(status: "failed",
      details: { snapshot: { status: "incomplete", prepared_source_manifest: {
        digest: "c" * 64, entries: [{ source_id: 1, algorithm_digest: "private-example" }] } } })
    row = Health::OperationJournal.call(website: @site, filters: { category: "discovery" })[:entries].first
    assert_equal run.id, row[:receipt_id]
    assert_equal 1, row.dig(:details, :prepared_source_entries)
    assert_equal "c" * 64, row[:prepared_source_manifest_digest]
    refute_includes row.to_json, "private-example"
  end

  test "configuration filtering joins only receipts with the same fingerprint kind before pagination" do
    digest = "b" * 64
    discovery = @site.resource_list_refresh_runs.create!(status: "imported", updated_at: 3.days.ago,
      details: { snapshot: { configuration_digest: digest, candidates: [{ discovered_url: "private" }] } })
    diagnostic = HealthDiagnosticRun.create!(website: @site, configuration_digest: digest, status: "completed")
    @site.transition_runs.create!(requested_at: Time.current, status: "completed", configuration_digest: digest)
    @site.event_lifecycle_runs.create!(mode: "apply", status: "completed", configuration_digest: digest, reference_time: Time.current)
    3.times { @site.resource_list_refresh_runs.create!(status: "failed") }
    filters = { configuration: "discovery_configuration:#{digest}" }
    first = Health::OperationJournal.call(website: @site, limit: 1, filters: filters)
    second = Health::OperationJournal.call(website: @site, limit: 1, filters: filters.merge(before: first[:next_before]))
    assert_equal [["HealthDiagnosticRun", diagnostic.id]], first[:entries].map { |row| row.values_at(:receipt_type, :receipt_id) }
    assert_equal [["ResourceListRefreshRun", discovery.id]], second[:entries].map { |row| row.values_at(:receipt_type, :receipt_id) }
    assert_equal 1, second[:entries].first.dig(:details, :captured_candidate_entries)
    refute_includes second.to_json, "private"
    assert_nil second[:next_before]
    invalid = Health::OperationJournal.call(website: @site, filters: { configuration: "transition_scope:invalid" })
    assert_empty invalid[:entries]
    assert invalid[:filter_errors].any?
  end

  test "combined filters find older failures before applying receipt limits" do
    old = @site.resource_list_refresh_runs.create!(status: "failed", updated_at: 3.days.ago)
    4.times { @site.resource_list_refresh_runs.create!(status: "imported", updated_at: 1.hour.ago) }
    @site.rollout_events.create!(from_mode: "legacy", to_mode: "shadow")
    filters = { category: "discovery", status: "attention", from: 3.days.ago.to_date.iso8601, to: 3.days.ago.to_date.iso8601 }
    report = Health::OperationJournal.call(website: @site, limit: 1, filters: filters)
    assert_equal [old.id], report[:entries].pluck(:receipt_id)
    refute report[:truncated]
    assert_empty report[:filter_errors]
  end

  test "state filtering respects incident state and recorded callback semantics" do
    MonitoringIssue.create!(fingerprint: "open", seedurl: @site.seedurl, message: "blocked", first_seen_at: 2.days.ago, last_seen_at: 1.day.ago)
    MonitoringIssue.create!(fingerprint: "resolved", seedurl: @site.seedurl, message: "blocked", first_seen_at: 2.days.ago,
      last_seen_at: 1.day.ago, resolved_at: Time.current)
    Message.create!(artifact: @site.seedurl, message: "Failed SHACL report")
    report = Health::OperationJournal.call(website: @site, filters: { status: "attention" })
    assert_equal ["open"], report[:entries].pluck(:status)
    report = Health::OperationJournal.call(website: @site, filters: { category: "delivery", status: "recorded" })
    assert_equal ["recorded"], report[:entries].pluck(:status)
  end

  test "sort and cursor traverse tied timestamps across producers in either direction" do
    %w[failed imported failed].each { |state| @site.resource_list_refresh_runs.create!(status: state) }
    @site.rollout_events.create!(from_mode: "legacy", to_mode: "shadow")
    %w[at category status].product(%w[asc desc]).each do |sort, direction|
      filters = { sort: sort, direction: direction }
      expected = Health::OperationJournal.call(website: @site, filters: filters)[:entries]
      first = Health::OperationJournal.call(website: @site, limit: 2, filters: filters)
      second = Health::OperationJournal.call(website: @site, limit: 2, filters: filters.merge(before: first.fetch(:next_before)))
      assert_equal expected, first[:entries] + second[:entries], "#{sort} #{direction}"
      assert_nil second[:next_before]
      assert_equal 4, expected.size
      values = expected.pluck(sort.to_sym)
      assert_equal(direction == "asc" ? values.sort : values.sort.reverse, values)
    end
  end

  test "invalid filters do not silently broaden the scope" do
    @site.resource_list_refresh_runs.create!(status: "failed")
    [{ category: "invalid" }, { status: "invalid" }, { from: "2026-02-30" },
      { from: "2026-12-02", to: "2026-12-01" }, { before: "bad" }, { category: ["discovery"] }].each do |filters|
      report = Health::OperationJournal.call(website: @site, filters: filters)
      assert_empty report[:entries]
      assert report[:filter_errors].any?
    end
  end

  test "exact matching totals precede cursor and limit and include all artifact Messages" do
    stamp = 1.hour.ago
    first = Message.create!(artifact: @site.seedurl, created_at: stamp, message: "Artsdata import result: {:code=>204}")
    Message.create!(artifact: @site.seedurl, created_at: stamp, message: "Unknown callback secret")
    Message.create!(artifact: @site.seedurl, created_at: stamp, message: "Relinked core events whose URI changed in graph")
    Message.create!(artifact: @site.seedurl, created_at: stamp - 1.second, message: "Passed SHACL")
    Message.create!(artifact: @site.seedurl, created_at: stamp + 1.second, message: "Passed SHACL")
    Message.create!(artifact: "other", created_at: stamp, message: "Passed SHACL")
    @site.resource_list_refresh_runs.create!(status: "failed", updated_at: stamp)
    filters = { category: "delivery", sort: "at", direction: "asc" }
    window = { after: stamp - 1.second, through: stamp }
    page = Health::OperationJournal.call(website: @site, filters: filters, window: window, limit: 2)
    assert_equal 3, page[:matching_count]
    assert_equal({ "delivery" => 3 }, page[:matching_counts])
    assert_equal first.id, page[:entries].first[:receipt_id]
    assert_equal "passed", page[:entries].first.dig(:details, :import_outcome)
    assert_equal "unclassified", page[:entries].last.dig(:details, :stage)
    refute_includes page.to_json, "secret"
    next_page = Health::OperationJournal.call(website: @site, filters: filters.merge(before: page[:next_before]), window: window, limit: 2)
    assert_equal 3, next_page[:matching_count]
    assert_equal "core_event_relink", next_page[:entries].sole.dig(:details, :stage)
    assert_nil next_page[:next_before]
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
