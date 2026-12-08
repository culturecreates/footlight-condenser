# frozen_string_literal: true

require "test_helper"

class EventLifecycle::SavedEvidenceAuditTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  self.fixture_table_names = []

  setup do
    @previous_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @at = Time.current.change(usec: 0)
    @site = Website.create!(name: "Saved audit", seedurl: "placedesarts-com", default_language: "fr")
    @class = RdfsClass.find_or_create_by!(name: "Event")
    @property = Property.create!(label: "Dates", uri: "http://schema.org/startDate", rdfs_class: @class, value_datatype: "xsd:dateTime")
    @source = @site.sources.create!(property: @property, selected: true, language: "", algorithm_value: "xpath=//time/@datetime")
    @documents = {}
    Distillator::CachedDocumentResolver.stubs(:call).with { |website:, url:| website.id == @site.id }.returns(nil)
    Distillator::FetchService.expects(:fetch_result).never
  end

  teardown do
    ActiveJob::Base.queue_adapter = @previous_adapter
  end

  def event(slug, language: "fr", identity: nil, marker: true, date: nil, cached: true)
    page = @site.webpages.create!(url: "https://example.org/#{language}/#{slug}", language: language,
      rdf_uri: identity || "urn:saved:#{slug}", rdfs_class: @class)
    save_document(page, marker: marker, date: date) if cached
    page
  end

  def save_document(page, marker:, date: nil)
    tag = page.language == "fr" ? "evenement_passe" : "past_event"
    html = "<html><div class='info__wrapper'>#{marker ? "<span data-tag='#{tag}'></span>" : ''}</div>#{date ? "<time datetime='#{date}'></time>" : ''}</html>"
    @documents[page.url] = Distillator::CachedDocumentResolver::Document.new(id: page.id, body: html, html: html,
      successful_refresh: @at - 1.day, scrape_date: @at - 1.day, http_response_code: 200, final_url: page.url,
      uri_key: page.url, provenance: { provider: "wringer", provider_record_id: page.id, lookup_key_kind: "normalized", read_only: true })
    Distillator::CachedDocumentResolver.stubs(:call).with { |website:, url:| website.id == @site.id && url == page.url }.returns(@documents[page.url])
  end

  def audit(ids: nil)
    rows = []
    summary = EventLifecycle::SavedEvidenceAudit.call(website: @site, as_of: @at, webpage_ids: ids) { |row| rows << row }
    [summary, rows]
  end

  test "mixed evidence progresses independently and dry-run changes no stored data or jobs" do
    old = event("old")
    future = event("future", marker: false, date: (@at.to_date + 30).iso8601)
    uncertain = event("undated", marker: false)
    missing = event("missing", cached: false)
    before = [@site.webpages.order(:id).map(&:attributes), Statement.order(:id).map(&:attributes)]
    assert_no_enqueued_jobs do
      assert_no_difference ["Distillator::FetchCache.count", "EventLifecycleRun.count", "EventLifecycleDecision.count", "ResourceListExclusion.count"] do
        summary, rows = audit
        assert_equal({ "excluded" => 1, "retained" => 1, "held" => 1, "unavailable" => 1 }, summary[:classifications])
        assert_equal [old.id, future.id, uncertain.id, missing.id], rows.map { |row| row[:webpage_id] }
        assert rows.all? { |row| row[:mode] == "dry_run" && row[:applied] == false && row[:resource_list_member].nil? }
        assert_equal 3, summary[:providers]["wringer"]
        assert_equal 1, summary[:providers]["unavailable"]
        assert_equal EventLifecycle::Evidence.implementation_digest, summary[:implementation_digest]
      end
    end
    assert_equal before, [@site.webpages.order(:id).map(&:attributes), Statement.order(:id).map(&:attributes)]
  end

  test "future extracted Dates on an established counterpart veto exclusion with pairing disabled" do
    fr = event("shared", identity: "urn:shared")
    en = event("shared", language: "en", identity: "urn:shared", marker: false, date: (@at.to_date + 30).iso8601)
    refute @site.auto_pair_events?
    assert_equal 0, Statement.where(webpage_id: [fr.id, en.id]).count
    summary, rows = audit
    assert_equal 2, summary[:classifications]["held"]
    assert rows.all? { |row| row[:reason] == "established_counterpart_lifecycle_disagrees" }
    assert_equal en.id, rows.find { |row| row[:webpage_id] == fr.id }[:evidence]["counterpart_evidence"].first["webpage_id"]
  end

  test "missing counterpart and provisional identity hold only affected Events" do
    fr = event("paired", identity: "urn:paired")
    event("paired", language: "en", identity: "urn:paired", cached: false)
    pending = event("pending")
    pending.update!(resource_list_identity_pending: true)
    safe = event("safe")
    summary, rows = audit
    assert_equal 1, summary[:classifications]["excluded"]
    by_id = rows.index_by { |row| row[:webpage_id] }
    assert_equal "established_counterpart_evidence_unavailable", by_id[fr.id][:reason]
    assert_equal "identity_pending", by_id[pending.id][:reason]
    assert_equal "excluded", by_id[safe.id][:classification]
  end

  test "reviewed past Dates that disagree with extraction are held and never overwritten" do
    page = event("reviewed", date: (@at.to_date - 10).iso8601)
    statement = page.statements.create!(source: @source, selected_individual: true, manual: true,
      status: "ok", cache: JSON.generate([(@at.to_date - 20).iso8601]))
    before = statement.reload.attributes
    _summary, rows = audit
    assert_equal "held", rows.first[:classification]
    assert_equal "reviewed_dates_conflict", rows.first[:reason]
    assert_equal before, statement.reload.attributes
  end

  test "failed Dates extraction cannot be mistaken for a successful empty result" do
    event("broken")
    @source.update!(algorithm_value: "ruby=raise 'bad Dates'")
    summary, rows = audit
    assert_equal 1, summary[:classifications]["unavailable"]
    assert_equal 0, summary[:classifications]["excluded"]
    assert_match(/blocked or failed/, rows.first[:reason])
    assert_equal 200, rows.first[:evidence]["fetch"]["http_status"]
  end

  test "live dry-run accepts a Wringer refresh after start but frozen audits do not" do
    page = event("refresh-after-start", cached: false)
    started = 5.minutes.ago
    observed = Time.current
    html = "<html><div class='info__wrapper'><span data-tag='evenement_passe'></span></div></html>"
    document = Distillator::CachedDocumentResolver::Document.new(id: 77, body: nil, html: html,
      successful_refresh: observed, scrape_date: observed, http_response_code: 200, final_url: nil,
      uri_key: Distillator::WringerUrlKey.call(page.url).uri_key,
      provenance: { provider: "wringer", provider_record_id: 77, lookup_key_kind: "normalized",
        fetched_by_wringer: true })
    Distillator::CachedDocumentResolver.stubs(:call).with { |website:, url:|
      website.id == @site.id && url == page.url
    }.returns(document)

    frozen_rows = []
    frozen = EventLifecycle::SavedEvidenceAudit.call(website: @site, as_of: started,
      webpage_ids: [page.id], allow_new_observations: false) { |row| frozen_rows << row }
    assert_equal "frozen", frozen[:reference_time_mode]
    assert_equal 1, frozen[:classifications]["unavailable"]
    assert_match(/newer than the reference/, frozen_rows.first[:reason])

    live_rows = []
    live = nil
    assert_no_difference ["Webpage.count", "Statement.count", "Distillator::FetchCache.count"] do
      live = EventLifecycle::SavedEvidenceAudit.call(website: @site, as_of: started,
        webpage_ids: [page.id], allow_new_observations: true) { |row| live_rows << row }
    end
    assert_equal "live", live[:reference_time_mode]
    assert_equal 1, live[:classifications]["excluded"]
    assert_equal "publisher_past_marker_with_successfully_empty_dates", live_rows.first[:reason]
    assert_equal observed.iso8601(6), live_rows.first[:evidence].dig("fetch", "source_fetched_at")
    assert_equal observed.iso8601(6), live_rows.first[:evidence]["reference_time"]
    assert_equal "wringer", live_rows.first[:evidence].dig("fetch", "provider")
  end

  test "explicit candidate selection rejects missing and foreign IDs rather than inventing missing URLs" do
    page = event("chosen")
    event("not-chosen", cached: false)
    summary, rows = audit(ids: [page.id])
    assert_equal 1, summary[:examined]
    assert_equal [page.id], rows.map { |row| row[:webpage_id] }
    [ [page.id, page.id], [0], ["1"], [Webpage.maximum(:id) + 1] ].each do |ids|
      assert_raises(ArgumentError) { audit(ids: ids) }
    end
  end
end
