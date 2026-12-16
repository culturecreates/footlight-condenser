require "test_helper"

class Health::TransitionObservationTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  test "dual fresh retrieval failure is diagnostic evidence not a serving outage or parity success" do
    page = health_event(1)
    run, evidence = completed_check([row(page, native: "failed", legacy: "unreachable")])
    report = Health::Assessment.call(website: @site)
    observation = report.fetch(:transition_observation)
    assert_equal [run.id, "observed", 1, 0, 0, 0], observation.values_at(:completed_run_id, :state, :selected_webpages,
      :condenser_results_available, :wringer_results_available, :paired_results_available)
    assert_equal "unverified", observation[:current_serving_health]
    assert_equal evidence.id, observation.dig(:evidence_ref, :id)
    assert_equal true, observation[:run_scope_comparable]
    refute report[:findings].any? { |finding| finding[:code] == "source_observation_blocked" }
    assert_nil Health::Assessment.call(website: @site, webpage: page)[:transition_observation]
  end

  test "a newer failed run and changed configuration preserve prior completed asymmetric observation" do
    page = health_event(1)
    run, = completed_check([row(page, native: "failed", legacy: "ok")])
    newer = @site.transition_runs.create!(requested_at: Time.current, completed_at: Time.current,
      status: "failed", configuration_digest: "newer")
    @sources.fetch(@title_property).update!(algorithm_value: "manual=changed")
    observation = Health::TransitionObservation.call(website: @site)
    assert_equal [newer.id, "failed", run.id, false], observation.values_at(:latest_run_id, :latest_run_status, :completed_run_id, :run_scope_comparable)
    assert_equal [0, 1, 0], observation.values_at(:condenser_results_available, :wringer_results_available, :paired_results_available)
    assert_equal "unverified", observation[:current_serving_health]
  end

  test "old cached and incomplete evidence cannot establish fresh retrieval counts" do
    page = health_event(1)
    _run, evidence = completed_check([row(page)], basis: "cached")
    assert_equal "unverified", Health::TransitionObservation.call(website: @site)[:state]
    evidence.update!(details: evidence.details.merge("fetch_basis" => "fresh_both", "representative_webpage_count" => 2))
    observation = Health::TransitionObservation.call(website: @site)
    assert_equal ["unverified", 2, nil, nil], observation.values_at(:state, :selected_webpages, :condenser_results_available, :wringer_results_available)
  end

  test "duplicate historical receipt URLs cannot satisfy selected coverage even when row counts match" do
    first = health_event(1)
    second = health_event(2)
    _run, evidence = completed_check([row(first), row(first)])
    evidence.update!(details: evidence.details.merge("representative_webpages" => [first.url, second.url]))
    observation = Health::TransitionObservation.call(website: @site)

    assert_equal "unverified", observation[:state]
    assert_equal 2, observation[:selected_webpages]
    assert_nil observation[:paired_results_available]
    assert_equal "unverified", observation[:current_serving_health]
  end

  test "current receipt identity mismatch cannot establish coverage despite matching URL counts" do
    first = health_event(1)
    second = health_event(2)
    _run, evidence = completed_check([row(first).merge(webpage_id: first.id), row(second).merge(webpage_id: first.id)])
    evidence.update!(details: evidence.details.merge("receipt_identity_basis" => "webpage_id_and_url_v1",
      "representative_webpages" => [first.url, second.url], "representative_webpage_ids" => [first.id, second.id]))
    observation = Health::TransitionObservation.call(website: @site)

    assert_equal "unverified", observation[:state]
    assert_nil observation[:condenser_results_available]
    assert_nil observation[:wringer_results_available]
    assert_nil observation[:paired_results_available]
  end

  test "contradictory duplicate phase receipts cannot silently replace one another" do
    page = health_event(1)
    run, evidence = completed_check([row(page)])
    run.transition_evidences.create!(website: @site, url: page.url, check_kind: "fetch_parity",
      status: "failed", checked_at: evidence.checked_at, details: evidence.details.merge(
        "representative_url_results" => [row(page, native: "failed", legacy: "unreachable")]))
    observation = Health::TransitionObservation.call(website: @site)

    assert_equal run.id, observation[:completed_run_id]
    assert_equal "unverified", observation[:state]
    assert_nil observation[:paired_results_available]
    assert_nil observation[:evidence_ref], "Neither contradictory phase receipt is authoritative"
  end

  test "historical audits are excluded and no observation does not become zero" do
    @site.transition_runs.create!(requested_at: Time.current, completed_at: Time.current, status: "completed",
      configuration_digest: "audit", check_options: { "include_retired" => true })
    observation = Health::TransitionObservation.call(website: @site)
    assert_equal ["unverified", nil, nil], observation.values_at(:state, :latest_run_id, :selected_webpages)
  end

  private

  def row(page, native: "passed", legacy: "ok")
    { url: page.url, fetch_status: native, legacy_lookup_status: legacy, attempted_condenser_fetch: true,
      compare_missing: { condenser: native != "passed", legacy: legacy != "ok" } }
  end

  def completed_check(rows, basis: "fresh_both")
    run = @site.transition_runs.create!(requested_at: 5.minutes.ago, completed_at: 1.minute.ago,
      status: "completed", configuration_digest: Distillator::TransitionFingerprint.call(@site))
    evidence = run.transition_evidences.create!(website: @site, url: rows.first.fetch(:url), check_kind: "fetch_parity",
      status: "checked", checked_at: 1.minute.ago, details: { fetch_basis: basis, representative_webpage_count: rows.size,
        representative_url_results: rows })
    [run, evidence]
  end
end
