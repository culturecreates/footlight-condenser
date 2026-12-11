# frozen_string_literal: true

require "test_helper"

class EventLifecycleRefreshGuardTest < ActiveJob::TestCase
  self.fixture_table_names = []

  setup do
    @previous_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @site = Website.create!(name: "Pre-fetch history", seedurl: "placedesarts-com", exclude_past_events: true)
    property = Property.create!(label: "Dates", uri: "urn:guard:dates", value_datatype: "xsd:dateTime",
      rdfs_class: RdfsClass.find_or_create_by!(name: "Event"))
    @source = @site.sources.create!(property: property, selected: true, language: "", algorithm_value: "xpath=//time/@datetime")
    @class = property.rdfs_class
    Distillator::FetchService.expects(:fetch_result).never
  end

  teardown do
    ActiveJob::Base.queue_adapter = @previous_adapter
  end

  def event(slug, identity: nil, language: "en")
    @site.webpages.create!(url: "https://example.org/#{language}/#{slug}", rdf_uri: identity || "urn:guard:#{slug}", language: language, rdfs_class: @class)
  end

  def document(page, past:, date: nil)
    marker = page.language == "fr" ? "evenement_passe" : "past_event"
    html = "<html><div class='info__wrapper'>#{past ? "<span data-tag='#{marker}'></span>" : ''}</div>#{date ? "<time datetime='#{date}'></time>" : ''}</html>"
    saved = Distillator::CachedDocumentResolver::Document.new(id: 1, body: html, html: html,
      successful_refresh: 1.day.ago, scrape_date: 1.day.ago, http_response_code: 200, final_url: page.url,
      uri_key: page.url, provenance: { provider: "wringer", read_only: true })
    Distillator::CachedDocumentResolver.stubs(:call).with { |website:, url:| website.id == @site.id && url == page.url }.returns(saved)
  end

  test "a previously queued Event is positively archived before ordinary fetching or removal" do
    page = event("old")
    document(page, past: true)
    before = page.reload.attributes
    Distillator::RefreshRunner.expects(:call).never
    Distillator::WebpageRemovalCandidate.expects(:call).never
    RefreshWebpageJob.perform_now(page.id)
    assert page.reload.archived_event?
    assert_equal before.except("archive_date", "updated_at"), page.attributes.except("archive_date", "updated_at")
    assert_equal "refresh_guard", @site.event_lifecycle_runs.sole.kind
    assert @site.event_lifecycle_runs.sole.decisions.sole.applied?
  end

  test "missing evidence and extraction errors do not ban or block unrelated ordinary acquisition" do
    missing, broken, undated = %w[missing broken undated].map { |slug| event(slug) }
    Distillator::CachedDocumentResolver.stubs(:call).returns(nil)
    document(broken, past: true)
    document(undated, past: false)
    @source.update!(algorithm_value: "ruby=raise 'Dates failed'")
    seen = []
    Distillator::RefreshRunner.stubs(:call).with { |webpage:, **| seen << webpage.id; true }.returns([])
    Distillator::WebpageRemovalCandidate.stubs(:call).returns(Struct.new(:delete?).new(false))
    [missing, broken, undated].each { |page| RefreshWebpageJob.perform_now(page.id) }
    assert_equal [missing.id, broken.id, undated.id], seen
    assert [missing, broken, undated].all? { |page| !page.reload.archived_event? }
    assert_equal 0, @site.event_lifecycle_runs.count
    assert_equal 0, @site.resource_list_exclusions.count
  end

  test "an independently future counterpart prevents a queued French page being archived with pairing off" do
    fr = event("same", identity: "urn:guard:shared", language: "fr")
    en = event("same", identity: "urn:guard:shared")
    document(fr, past: true)
    document(en, past: false, date: (Time.zone.today + 30).iso8601)
    Distillator::RefreshRunner.expects(:call).with { |webpage:, **| webpage.id == fr.id }.returns([])
    Distillator::WebpageRemovalCandidate.stubs(:call).returns(Struct.new(:delete?).new(false))
    RefreshWebpageJob.perform_now(fr.id)
    refute fr.reload.archived_event?
    refute en.reload.archived_event?
    refute @site.auto_pair_events?
    assert_equal 0, @site.resource_list_exclusions.count
  end
end
