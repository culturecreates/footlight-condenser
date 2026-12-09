require "test_helper"

class EventLifecycleRunTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @site = Website.create!(name: "Historical operation", seedurl: "historical-operation")
    @page = @site.webpages.create!(url: "https://example.org/event", language: "en", rdf_uri: "urn:historical:identity",
      rdfs_class: RdfsClass.find_or_create_by!(name: "Event"))
  end

  def create_run(**attributes)
    @site.event_lifecycle_runs.create!(mode: "dry_run", reference_time: Time.current, configuration_digest: "saved-inputs",
      inputs: { webpages: [{ id: @page.id }] }, **attributes)
  end

  def create_decision(run)
    run.decisions.create!(webpage: @page, original_webpage_id: @page.id, url: @page.url, language: @page.language,
      rdf_uri: @page.rdf_uri, outcome: "held", reason: "saved_evidence_missing", evidence: { source: "saved_documents" })
  end

  test "the database prevents concurrent stored-page executions without conflating dry-run and apply" do
    first = create_run
    assert_equal 1, first.total
    refute first.finished?
    assert_raises(ActiveRecord::RecordNotUnique) do
      EventLifecycleRun.transaction(requires_new: true) { create_run(mode: "apply") }
    end
    first.update!(status: "completed", completed_at: Time.current)
    assert first.finished?
    second = create_run(mode: "apply")
    assert_equal [second.id], @site.event_lifecycle_runs.active.pluck(:id)
    assert_equal "dry_run", first.reload.mode
    assert_equal "apply", second.mode
    assert_raises(ActiveRecord::RecordInvalid) { create_run(mode: "surprise", status: "completed") }
  end

  test "decisions preserve their original evidence and reject duplicate delivery" do
    run = create_run
    row = create_decision(run)
    before = row.reload.attributes
    assert_raises(ActiveRecord::RecordNotSaved) { row.update!(outcome: "excluded", evidence: {}) }
    assert_equal before, row.reload.attributes
    assert_raises(ActiveRecord::RecordNotUnique) do
      EventLifecycleDecision.transaction(requires_new: true) { create_decision(run) }
    end
    assert_equal 1, run.decisions.count
  end

  test "an explicitly deleted Webpage does not erase its historical decision or original identity" do
    row = create_decision(create_run)
    original_id, original_uri, original_evidence = row.original_webpage_id, row.rdf_uri, row.evidence
    @page.destroy!
    assert_nil row.reload.webpage_id
    assert_equal original_id, row.original_webpage_id
    assert_equal original_uri, row.rdf_uri
    assert_equal original_evidence, row.evidence
  end
end
