# frozen_string_literal: true

require "test_helper"

class EventLifecycle::StoredPageOperationTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @site = Website.create!(name: "Independent lifecycle", seedurl: "placedesarts-com")
    @site.update!(exclude_past_events: true)
    @property = Property.create!(label: "Dates", uri: "http://schema.org/startDate",
      rdfs_class: RdfsClass.find_or_create_by!(name: "Event"), value_datatype: "xsd:dateTime")
    @source = @site.sources.create!(property: @property, selected: true, language: "", algorithm_value: "xpath=//time/@datetime")
    @page = @site.webpages.create!(url: "https://example.org/operation", language: "en", rdfs_class: @property.rdfs_class, rdf_uri: "urn:operation:stable")
    Distillator::FetchService.expects(:fetch_result).never
    @policy = EventLifecycle::Policy.for(@site)
    @observed = Time.current - 1.day
    set_document(past: true)
  end

  def set_document(past:, date: nil)
    html = "<html><div class='info__wrapper'>#{past ? '<span data-tag="past_event"></span>' : ''}</div>#{date ? "<time datetime='#{date}'></time>" : ''}</html>"
    document = Distillator::CachedDocumentResolver::Document.new(id: 1, body: html, html: html,
      successful_refresh: @observed, scrape_date: @observed, http_response_code: 200, final_url: @page.url,
      uri_key: @page.url, provenance: { provider: "wringer", provider_record_id: 1, lookup_key_kind: "normalized", read_only: true })
    Distillator::CachedDocumentResolver.stubs(:call).with { |website:, url:| website.id == @site.id && url == @page.url }.returns(document)
  end

  def execute(mode = "apply")
    run = EventLifecycle::StoredPageOperation.start!(website: @site, mode: mode)
    EventLifecycle::StoredPageOperation.advance!(run.id, expected_batch: 1).reload
  end

  test "application archives only the Event field and journals immutable proof with exact identity preservation" do
    title = Property.create!(label: "Title", uri: "urn:operation:title", rdfs_class: @property.rdfs_class)
    source = @site.sources.create!(property: title, selected: true, language: "en", algorithm_value: "manual=Reviewed title")
    statement = @page.statements.create!(source: source, selected_individual: true, manual: true, cache: "Reviewed title", status: "ok")
    original_statement, original_page = statement.reload.attributes, @page.reload.attributes
    run = execute
    assert_equal "completed", run.status
    assert_equal({ "excluded" => 1, "retained" => 0, "held" => 0, "unavailable" => 0, "applied" => 1, "reopened" => 0 }, run.counts)
    decision = run.decisions.sole
    assert decision.applied?
    assert_equal "archived", decision.evidence.dig("application", "action")
    assert_equal original_page["archive_date"], decision.prior_archive_date
    assert_equal original_page.except("archive_date", "updated_at"), @page.reload.attributes.except("archive_date", "updated_at")
    assert_equal original_statement, statement.reload.attributes
    receipt = @site.resource_list_exclusions.sole
    assert_equal run.id, receipt.evidence.dig("application", "run_id")
    assert receipt.current?(ResourceLists::DiscoveryConfiguration.digest(@site))
    assert_equal 0, @site.resource_list_refresh_runs.count
  end

  test "dry-run journals proposals without archiving and duplicate delivery cannot apply twice" do
    before = @page.reload.attributes
    run = execute("dry_run")
    assert_equal 1, run.counts["excluded"]
    assert_equal 0, run.counts["applied"]
    assert_equal before, @page.reload.attributes
    assert_no_difference ["EventLifecycleDecision.count", "ResourceListExclusion.count"] do
      EventLifecycle::StoredPageOperation.advance!(run.id, expected_batch: 1)
    end
    apply = execute
    assert_equal 1, apply.counts["applied"]
    repeated = execute
    assert_equal 0, repeated.counts["applied"]
    assert_equal "already_archived_not_adopted", repeated.decisions.sole.reason
    assert_equal apply.id, @site.resource_list_exclusions.sole.evidence.dig("application", "run_id")
  end

  test "fresh future Dates reopen only an intact policy archive without changing Statements or RDF identity" do
    original_archive = @page.reload.attribute_in_database("archive_date")
    first = execute
    set_document(past: false, date: (Time.zone.today + 30).iso8601)
    reopened = execute
    assert_equal 1, reopened.counts["reopened"]
    assert_equal 1, reopened.counts["applied"]
    assert_equal "retained", reopened.decisions.sole.outcome
    assert_equal "reopened", reopened.decisions.sole.evidence.dig("application", "action")
    assert_equal original_archive, @page.reload.attribute_in_database("archive_date")
    assert_equal "urn:operation:stable", @page.rdf_uri
    assert_equal 0, @site.resource_list_exclusions.count
    assert_equal [(Time.zone.today + 30).iso8601], @site.resource_list_date_evidences.sole.dates
    assert_match(/independently verified/, ResourceLists::HistoricalExclusion.protection_reason(website: @site, url: @page.url))
    assert first.decisions.sole.reload.applied?
    assert_equal 0, execute.counts["applied"], "Reopening is idempotent"
  end

  test "manual archives and changed policy archives require review and are never adopted" do
    @page.update_columns(archive_date: 1.month.ago)
    historical = execute
    refute historical.decisions.sole.applied?
    assert_equal 0, @site.resource_list_exclusions.count
    set_document(past: false, date: (Time.zone.today + 30).iso8601)
    before = @page.reload.attributes
    reviewed = execute
    assert_equal "held", reviewed.decisions.sole.outcome
    assert_equal "current_evidence_manual_or_changed_archive_requires_review", reviewed.decisions.sole.reason
    assert_equal before, @page.reload.attributes
    @page.update_columns(archive_date: 1.year.from_now)
    set_document(past: true)
    execute
    @page.touch
    set_document(past: false, date: (Time.zone.today + 30).iso8601)
    assert_equal "held", execute.decisions.sole.outcome
  end

  test "a changed DSL stales an operation before any Event mutations" do
    run = EventLifecycle::StoredPageOperation.start!(website: @site, mode: "apply")
    @source.update!(algorithm_value: "xpath=//different-dates")
    before = @page.reload.attributes
    EventLifecycle::StoredPageOperation.advance!(run.id)
    assert_equal "stale", run.reload.status
    assert_equal "configuration_changed", run.error_code
    assert_equal 0, run.decisions.count
    assert_equal before, @page.reload.attributes
  end

  test "ownership changes hold the page and an interrupted transaction rolls back archive and journal together" do
    run = EventLifecycle::StoredPageOperation.start!(website: @site, mode: "apply")
    @page.update!(rdf_uri: "urn:reviewed:new")
    EventLifecycle::StoredPageOperation.advance!(run.id)
    assert_equal "held", run.decisions.sole.outcome
    assert_equal "urn:operation:stable", run.decisions.sole.rdf_uri
    assert_equal "urn:reviewed:new", @page.reload.rdf_uri
    another = EventLifecycle::StoredPageOperation.start!(website: @site, mode: "apply")
    before = @page.reload.attributes
    EventLifecycleDecision.any_instance.stubs(:save!).raises(RuntimeError, "interrupted journal")
    assert_raises(RuntimeError) { EventLifecycle::StoredPageOperation.advance!(another.id) }
    assert_equal before, @page.reload.attributes
    assert_equal 0, another.decisions.count
    assert_equal "queued", another.reload.status
    assert_equal 0, @site.resource_list_exclusions.count
    EventLifecycleDecision.any_instance.unstub(:save!)
    EventLifecycle::StoredPageOperation.advance!(another.id)
    assert_equal 1, another.reload.counts["applied"]
  end

  test "bounded batches preserve the initial scope and ignore duplicate or premature continuations" do
    tiny = EventLifecycle::Policy.new(seedurl: @policy.seedurl, profile: @policy.profile, inherited: false,
      markers: @policy.markers, configuration: @policy.configuration.merge("batch_size" => 1))
    EventLifecycle::Policy.stubs(:for).returns(tiny)
    other = @site.webpages.create!(url: "https://example.org/unavailable", language: "en", rdfs_class: @property.rdfs_class, rdf_uri: "urn:operation:other")
    Distillator::CachedDocumentResolver.stubs(:call).with { |website:, url:| url == other.url }.returns(nil)
    run = execute
    assert_equal "waiting", run.status
    assert_equal 1, run.cursor
    assert_no_difference "EventLifecycleDecision.count" do
      EventLifecycle::StoredPageOperation.advance!(run.id, expected_batch: 1)
      EventLifecycle::StoredPageOperation.advance!(run.id, expected_batch: 2)
    end
    travel_to(run.next_batch_at + 1.second) do
      EventLifecycle::StoredPageOperation.advance!(run.id, expected_batch: 2)
    end
    assert_equal "completed", run.reload.status
    assert_equal 2, run.cursor
    assert_equal 1, run.counts["unavailable"]
    assert_equal 1, run.counts["applied"]
  end
end
