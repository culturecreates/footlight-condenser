require "test_helper"

class Health::ExecutionProvenanceTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  test "actual expanded library revisions are fingerprinted at evaluation time" do
    library = DslLibraryEntry.create!(name: "HEALTH_EXECUTION_PROOF", body: "manual=first")
    source = @sources.fetch(@title_property)
    source.update!(algorithm_value: "$$HEALTH_EXECUTION_PROOF$$")
    observation = page_fetch.observe_statement!
    assert_equal ["first"], runner(source.id).run(source.algorithm_value)
    first = observation.snapshot(result: "saved", recorded_at: Time.current)
    library.update!(body: "manual=second")
    observation = page_fetch.observe_statement!
    assert_equal ["second"], runner(source.id).run(source.algorithm_value)
    second = observation.snapshot(result: "saved", recorded_at: Time.current)
    a, b = first.fetch("executions").first, second.fetch("executions").first
    assert_equal source.id, a["source_id"]
    assert_equal Dsl::Core::AlgorithmRunner::CONTRACT_VERSION, a["contract"]
    assert_equal a["algorithm_digest"], b["algorithm_digest"]
    refute_equal a["expanded_steps_digest"], b["expanded_steps_digest"]
    refute_equal a["library_revision_digest"], b["library_revision_digest"]
    assert_equal 1, a["library_revision_count"]
    refute_includes first.to_json, "manual=first"
    refute_includes second.to_json, "manual=second"
  end

  test "failed expansion does not claim execution and successful expansion is not proof of saved result" do
    observation = page_fetch.observe_statement!
    assert_equal "abort_update", runner(nil).run("$$UNKNOWN_HEALTH_PROOF$$").first
    refute observation.snapshot(result: "failed", recorded_at: Time.current).key?("executions")
    assert_equal ["value"], runner(nil).run("manual=value")
    proof = observation.snapshot(result: "failed", recorded_at: Time.current)
    assert_equal "failed", proof["result"]
    assert_equal 1, proof.fetch("executions").size
    refute proof.fetch("executions").first.key?("source_id")
  end

  test "multiple evaluations on shared observation are bounded and saved proof is independent" do
    observation = page_fetch.observe_statement!
    runner(1).run("manual=first")
    saved = observation.snapshot(result: "saved", recorded_at: Time.current)
    (Statements::FetchProvenance::MAX_EXECUTIONS + 1).times { runner(2).run("manual=next") }
    attempt = observation.snapshot(result: "failed", recorded_at: Time.current)
    assert_equal 1, saved.fetch("executions").size
    assert_equal Statements::FetchProvenance::MAX_EXECUTIONS, attempt.fetch("executions").size
    assert_equal true, attempt["executions_incomplete"]
    assert_equal [1, 2], attempt.fetch("executions").map { |row| row["source_id"] }.uniq
  end

  private

  def page_fetch
    @page_fetch ||= Statements::PageFetch.new(render_js: false, scrape_options: {})
  end

  def runner(source_id)
    Dsl::Core::AlgorithmRunner.new(url: "https://example.org", render_js: false,
      scrape_options: { page_fetch: page_fetch, log_context: { source_id: source_id } },
      tracer: Dsl::Tracing::NullTracer.new)
  end
end
