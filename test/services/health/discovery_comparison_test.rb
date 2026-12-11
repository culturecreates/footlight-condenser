require "test_helper"

class Health::DiscoveryComparisonTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  test "observed URL churn and proposed identity changes are separate from prepared Source changes" do
    a = capture(%w[a b c], keys: %w[one two three], program: "a")
    b = capture(%w[b c d e], keys: %w[two changed four five], program: "b")
    report = compare(b)
    assert_equal a.id, report.dig(:before, :run_id)
    assert_equal [3, 4, 1, 2, 1, 2, 1], report[:candidate_comparison].values_at(:before, :after, :net, :newly_observed,
      :no_longer_observed, :retained, :changed_proposed_identity)
    assert_equal "observed", report.dig(:candidate_comparison, :state)
    assert_equal 1, report.dig(:prepared_source_comparison, :changed)
    assert_equal ["prepared_steps_digest"], report.dig(:prepared_source_comparison, :changes, 0, :fields)
    assert_equal "unverified", report[:causality]
    refute_includes report.to_json, "https://example.org/"
  end

  test "complete empty capture and recovery are observable without claiming deletion" do
    capture(%w[a b])
    empty = capture([])
    report = compare(empty)
    assert_equal "no_event_discovery", report.dig(:after, :capture_state)
    assert_equal [2, 0, 2], report[:candidate_comparison].values_at(:before, :after, :no_longer_observed)
    recovered = capture(%w[a b c])
    assert_equal [0, 3, 3], compare(recovered)[:candidate_comparison].values_at(:before, :after, :newly_observed)
  end

  test "failed intervening capture is not skipped and partial results never imply removals" do
    capture(%w[a b c])
    failed = capture([], errors: ["fetch failed"], program: "b")
    report = compare(failed)
    assert_equal "incomplete_capture", report.dig(:candidate_comparison, :reason)
    assert_nil report.dig(:candidate_comparison, :no_longer_observed)
    assert_equal 1, report.dig(:prepared_source_comparison, :changed)
    recovery = capture(%w[a b])
    report = compare(recovery)
    assert_equal failed.id, report.dig(:before, :run_id)
    assert_equal "incomplete_capture", report.dig(:candidate_comparison, :reason)
  end

  test "changed list scope prevents membership deltas" do
    capture(%w[a b])
    report = compare(capture(%w[c], page_id: 42))
    assert_equal "different_list_scope", report.dig(:candidate_comparison, :reason)
    assert_nil report.dig(:candidate_comparison, :net)
  end

  test "unavailable or tampered receipts and first retained run remain unverified" do
    first = capture(%w[a])
    assert_nil compare(first)[:before]
    missing = @site.resource_list_refresh_runs.create!(status: "failed")
    report = compare(missing)
    assert_nil report.dig(:after, :captured_candidate_entries)
    assert_equal "unverified", report.dig(:candidate_comparison, :state)
    tampered = capture(%w[b])
    payload = tampered.details.deep_dup
    payload["snapshot"]["candidates"].clear
    tampered.update!(details: payload)
    assert_equal "unverified", compare(tampered).dig(:after, :capture_state)
  end

  test "older snapshots can compare membership but cannot establish Source differences" do
    capture(%w[a], manifest: false)
    report = compare(capture(%w[b]))
    assert_equal "observed", report.dig(:candidate_comparison, :state)
    assert_equal "unverified", report.dig(:prepared_source_comparison, :state)
  end

  test "scope is limited to the Website and comparison makes no changes" do
    run = capture(%w[a])
    other = Website.create!(name: "Other", seedurl: "other")
    foreign = other.resource_list_refresh_runs.create!(status: "failed")
    assert_raises(ActiveRecord::RecordNotFound) { compare(foreign) }
    assert_no_difference ["ResourceListRefreshRun.count", "HealthSourceCheckpoint.count", "Webpage.count", "Statement.count"] do
      compare(run)
    end
  end

  private

  def compare(run)
    Health::DiscoveryComparison.call(website: @site, run_id: run.id)
  end

  def capture(names, keys: names, program: "a", errors: [], page_id: 17, manifest: true)
    inputs = { "version" => 1, "basis" => "prepared_source_inputs", "runner_contract" => "v1",
      "entries" => [{ "resource_list_webpage_id" => page_id, "owner_website_id" => @site.id,
        "role" => "Webpage URL List", "source_id" => @sources.fetch(@title_property).id,
        "algorithm_digest" => "a" * 64, "prepared_steps_digest" => program * 64 }] }
    inputs["digest"] = ResourceLists::DiscoverySnapshot.digest_for(inputs)
    snapshot = ResourceLists::DiscoverySnapshot.new(website_id: @site.id, configuration_digest: program * 64,
      pages: [{ webpage_id: page_id, owner_website_id: @site.id, language: "fr", status: "passed",
        results: { "Webpage URL List" => { values: names.map { |name| "https://example.org/#{name}" } },
          "URI List" => { values: keys.map { |key| "urn:proposal:#{key}" } } } }],
      proofs: [{ status: "complete" }], errors: errors, prepared_source_manifest: (inputs if manifest))
    @site.resource_list_refresh_runs.create!(status: errors.any? ? "failed" : "imported",
      completed_at: Time.current, details: { snapshot: snapshot.to_h })
  end
end
