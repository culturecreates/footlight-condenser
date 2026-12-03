require "test_helper"

class ResourceLists::WebpageAcquisitionTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  self.fixture_table_names = []

  setup do
    @adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @site = Website.create!(name: "Acquisition", seedurl: "acquisition", default_language: "fr", distillator_mode: "active")
    @event = RdfsClass.find_or_create_by!(name: "Event")
    @list = RdfsClass.find_or_create_by!(name: "ResourceList")
    @lists = %w[fr en].to_h do |language|
      page = @site.webpages.create!(url: "https://example.org/#{language}/list", rdf_uri: "urn:list:#{language}", language: language, rdfs_class: @list)
      { "Webpage URL List" => "xpath=//a/@href", "URI List" => '%%RL-URL%%;uri="footlight"', "RDF Class" => "manual=Event" }.each do |label, dsl|
        property = Property.find_or_create_by!(rdfs_class: @list, label: label) { |p| p.uri = "urn:list:#{label.parameterize}" }
        source = @site.sources.create!(property: property, language: language, selected: true, algorithm_value: dsl)
        page.statements.create!(source: source, selected_individual: true, status: "ok", cache: label == "RDF Class" ? "Event" : '["last-good"]')
      end
      [language, page]
    end
    { "Dates" => ["xpath=//time/@datetime", "xsd:dateTime"], "Title" => ["xpath=//h1", "xsd:string"], "Location" => ['manual=["Venue","Place",["Venue","https://example.org/venue"]]', "xsd:string"] }.each do |label, (dsl, datatype)|
      property = Property.create!(rdfs_class: @event, label: label, uri: "urn:event:#{label.downcase}", value_datatype: datatype)
      (label == "Title" ? %w[fr en] : [""]).each do |language|
        @site.sources.create!(property: property, language: language, selected: true, auto_review: true, algorithm_value: dsl)
      end
    end
    @site.update!(auto_pair_events: true)
    Distillator::FetchGuard.stubs(:check_url).returns(Struct.new(:allowed?).new(true))
    clear_enqueued_jobs
  end

  teardown { ActiveJob::Base.queue_adapter = @adapter }

  def url(language, slug) = "https://example.org/#{language}/#{slug}"
  def page(language, slug) = @site.webpages.find_by!(url: url(language, slug))
  def response(target, body, code: 200)
    { status: code == 200 ? :ok : :abort, body: body, raw_body: body, final_url: target, http_code: code, headers: {}, redirect_chain: [], wringer: {} }
  end

  def discover(fr: %w[bonjour salut], en: %w[hello hi], failed: nil)
    { "fr" => fr, "en" => en }.each do |language, slugs|
      target = @lists.fetch(language).url
      body = "<html>#{slugs.map { |slug| "<a href='#{url(language, slug)}'>Event</a>" }.join}</html>"
      Distillator::FetchService.expects(:fetch_result).once.with { |**args| args[:url] == target }.returns(response(target, body, code: language == failed ? 503 : 200))
    end
    ResourceLists::CoordinatedRefresh.call(website: @site)
  rescue ResourceLists::CoordinatedRefresh::Invalid
    raise unless failed
    @site.resource_list_refresh_runs.order(id: :desc).first
  end

  def extract(language, slug, date: "2027-03-01T20:00:00-05:00")
    record = page(language, slug)
    body = "<html lang='#{language}'><h1>#{slug}</h1><time datetime='#{date}'></time></html>"
    Distillator::FetchService.expects(:fetch_result).once.with { |**args| args[:url] == record.url }.returns(response(record.url, body))
    RefreshWebpageJob.perform_now(record.id)
    assert record.reload.statements.joins(source: :property).where(properties: { label: "Dates" }).exists?
    record
  end

  def reconcile(run)
    Distillator::FetchService.expects(:fetch_result).never
    ResourceLists::CoordinatedRefresh.call(website: @site, reconcile_run_id: run.id)
  end

  def review_pairs(*pairs)
    audit = ResourceLists::StoredPairingAudit.call(website: @site)
    digest = ResourceLists::PairingReview.inventory_digest(audit)
    pairs.each do |en, fr|
      ResourceLists::PairingReview.call(website: @site, en_url: url("en", en), fr_url: url("fr", fr),
        action: "pair", reviewer: "QA", expected_digest: digest)
    end
  end

  test "partial extraction progresses independently and reconciliation reuses normal saved evidence" do
    run = discover
    assert_equal 4, @site.webpages.event_pages.count
    assert_equal 4, @site.webpages.event_pages.where(resource_list_identity_pending: true).count
    assert_enqueued_jobs 4, only: RefreshWebpageJob
    extract("fr", "bonjour")
    extract("en", "hello")
    # Dates were extracted independently. The natural-order preview does not
    # supply an authoritative pairing key; review the correspondence instead.
    review_pairs(["hello", "bonjour"])
    result = reconcile(run)
    assert_equal "imported_with_issues", result.status
    assert_equal page("fr", "bonjour").rdf_uri, page("en", "hello").rdf_uri
    assert_not page("fr", "bonjour").resource_list_identity_pending?
    assert page("en", "hi").resource_list_identity_pending?
    assert_equal 4, @site.webpages.event_pages.count
    extract("fr", "salut", date: "2027-03-02T20:00:00-05:00")
    extract("en", "hi", date: "2027-03-02T20:00:00-05:00")
    review_pairs(["hi", "salut"])
    assert_equal "imported", reconcile(run).status
    assert_equal 4, Webpage.pages_of_publishable_events.where(website_id: @site.id).count
    before = Statement.order(:id).pluck(:id, :cache, :manual, :selected_individual)
    assert_equal "imported", reconcile(run).status
    assert_equal before, Statement.order(:id).pluck(:id, :cache, :manual, :selected_individual)
  end

  test "missing counterparts and incomplete list fetches never block the available webpages" do
    run = discover(fr: %w[bonjour], failed: "en")
    assert_equal "incomplete", run.details.dig("snapshot", "status")
    assert_enqueued_jobs 1, only: RefreshWebpageJob
    assert_equal 1, @site.webpages.event_pages.count
    extract("fr", "bonjour")
    assert_raises(ResourceLists::CoordinatedRefresh::Invalid) { reconcile(run) }
    assert page("fr", "bonjour").resource_list_identity_pending?
    assert_equal '["last-good"]', @lists["fr"].statements.joins(source: :property).find_by!(properties: { label: "Webpage URL List" }).cache
  end

  test "completed partial import exports only resolved owners and proposed list keys cannot promote held acquisitions" do
    owner = @site.webpages.create!(url: url("fr", "bonjour"), language: "fr", rdf_uri: "urn:reviewed:owner", rdfs_class: @event)
    title_source = @site.sources.joins(:property).find_by!(language: "fr", properties: { label: "Title" })
    manual = owner.statements.create!(source: title_source, cache: "Reviewed title", manual: true, selected_individual: true, status: "ok")
    before = manual.reload.attributes
    run = discover
    %w[fr en].each do |language|
      (language == "fr" ? %w[bonjour salut] : %w[hello hi]).each { |slug| extract(language, slug) }
    end
    review_pairs(["hello", "bonjour"])
    result = reconcile(run)
    assert_equal "imported_with_issues", result.status
    assert result.details.fetch("held_candidates").key?(url("en", "hi"))
    held = [page("fr", "salut"), page("en", "hi")]
    provisional = held.map(&:rdf_uri)
    assert held.all?(&:resource_list_identity_pending?)
    assert_equal [owner.rdf_uri], EventsController.new.publishable_events(@site.seedurl)
    assert_equal [owner.rdf_uri], JsonldGenerator.load_all_statements([owner.rdf_uri, *provisional]).keys
    exported = ExportArtsdataService.call(seedurl: @site.seedurl)
    assert_includes exported, owner.rdf_uri
    provisional.each { |identity| refute_includes exported, identity }
    assert_equal before, manual.reload.attributes

    @lists.each_value do |list|
      lists = list.statements.joins(source: :property).to_h { |statement| [statement.source.property.label, statement.cache] }
      urls = JSON.parse(lists.fetch("Webpage URL List"))
      keys = JSON.parse(lists.fetch("URI List"))
      held_key = keys.fetch(urls.index(held.find { |record| record.language == list.language }.url))
      assert_not_includes provisional, held_key
      assert_empty JsonldGenerator.load_uri_statements(held_key)
      refute_includes exported, held_key
      assert_no_difference ["Webpage.count", "Statement.count"] do
        AddWebpagesJob.perform_now(list.id, selected_only: true, refresh_new: false,
          expected_discovery: { website_id: @site.id, contents_digest: Distillator::TransitionEventInventory.list_digest(urls, keys) })
      end
    end
    assert_equal provisional, held.map { |record| record.reload.rdf_uri }
    assert held.all?(&:resource_list_identity_pending?)
    assert_equal before, manual.reload.attributes
    assert_equal [owner.rdf_uri], EventsController.new.publishable_events(@site.seedurl)
  end

  test "wrong initial order and equal Date collisions retain every page and its extracted statements" do
    run = discover(en: %w[hi hello])
    %w[fr en].each do |language|
      (language == "fr" ? %w[bonjour salut] : %w[hello hi]).each { |slug| extract(language, slug) }
    end
    assert_equal "imported_with_issues", reconcile(run).status
    assert_equal 4, @site.webpages.event_pages.distinct.count(:rdf_uri)
    assert_equal 4, @site.webpages.event_pages.where(resource_list_identity_pending: true).count
    assert_empty Webpage.pages_of_publishable_events.where(website_id: @site.id)
    pending_uri = page("en", "hello").rdf_uri
    assert_empty JsonldGenerator.load_uri_statements(pending_uri)
    dates = Statement.joins(source: :property).where(properties: { label: "Dates" }).order(:id).pluck(:id, :cache)
    audit = ResourceLists::StoredPairingAudit.call(website: @site)
    token = ResourceLists::PairingReview.inventory_digest(audit)
    [["hello", "bonjour"], ["hi", "salut"]].each do |en, fr|
      ResourceLists::PairingReview.call(website: @site, en_url: url("en", en), fr_url: url("fr", fr), action: "pair", reviewer: "QA", expected_digest: token)
    end
    assert_equal "imported", reconcile(run).status
    assert_equal dates, Statement.joins(source: :property).where(properties: { label: "Dates" }).order(:id).pluck(:id, :cache)
    assert_equal 2, @site.webpages.event_pages.distinct.count(:rdf_uri)
  end

  test "a reviewed existing owner and its manual Statements survive an interrupted unrelated fetch" do
    owner = @site.webpages.create!(url: url("fr", "bonjour"), language: "fr", rdf_uri: "urn:reviewed:owner", rdfs_class: @event)
    title = @site.sources.joins(:property).find_by!(properties: { label: "Title" })
    manual = owner.statements.create!(source: title, cache: "Reviewed", manual: true, selected_individual: true, status: "ok")
    before = manual.reload.attributes
    run = discover
    failed = page("en", "hi")
    Distillator::RefreshRunner.expects(:call).with { |**args| args[:webpage].id == failed.id }.raises(Timeout::Error)
    assert_raises(Timeout::Error) { RefreshWebpageJob.perform_now(failed.id) }
    assert failed.reload.resource_list_identity_pending?
    Distillator::RefreshRunner.unstub(:call)
    extract("fr", "bonjour")
    extract("en", "hello")
    review_pairs(["hello", "bonjour"])
    reconcile(run)
    assert_equal "urn:reviewed:owner", page("en", "hello").rdf_uri
    assert_equal before, manual.reload.attributes
    assert_equal "urn:reviewed:owner", owner.reload.rdf_uri
    assert page("en", "hi").resource_list_identity_pending?
    extract("en", "hi", date: "2027-03-02T20:00:00-05:00")
    extract("fr", "salut", date: "2027-03-02T20:00:00-05:00")
    review_pairs(["hi", "salut"])
    assert_equal "imported", reconcile(run).status
    assert_equal before, manual.reload.attributes
  end

  test "disjoint supplied keys do not gate acquisition and corrected keys reuse extracted pages" do
    uri_sources = @site.sources.joins(:property).where(properties: { label: "URI List" })
    uri_sources.update_all(algorithm_value: '%%RL-URL%%;ruby=$array.map { |url| "footlight:acquisition_#{url.split("/").last}" }')
    run = discover(en: %w[hi hello])
    %w[fr en].each do |language|
      (language == "fr" ? %w[bonjour salut] : %w[hello hi]).each do |slug|
        extract(language, slug, date: %w[salut hi].include?(slug) ? "2027-03-02T20:00:00-05:00" : "2027-03-01T20:00:00-05:00")
      end
    end
    assert_equal "imported_with_issues", reconcile(run).status
    assert_equal 4, @site.webpages.event_pages.where(resource_list_identity_pending: true).count
    original_pages = @site.webpages.event_pages.order(:id).pluck(:id, :url)
    original_statements = Statement.order(:id).pluck(:id, :cache, :manual, :selected_individual)
    keys = { "bonjour" => "one", "hello" => "one", "salut" => "two", "hi" => "two" }
    uri_sources.update_all(algorithm_value: "%%RL-URL%%;ruby=$array.map { |url| \"footlight:acquisition_\" + #{keys.inspect}.fetch(url.split('/').last) }")
    clear_enqueued_jobs
    assert_equal "imported", discover(en: %w[hi hello]).status
    assert_enqueued_jobs 0, only: RefreshWebpageJob
    assert_equal original_pages, @site.webpages.event_pages.order(:id).pluck(:id, :url)
    event_statement_ids = @site.webpages.event_pages.joins(:statements).pluck("statements.id")
    assert_equal original_statements.select { |row| event_statement_ids.include?(row.first) },
      Statement.where(id: event_statement_ids).order(:id).pluck(:id, :cache, :manual, :selected_individual)
    assert_equal page("en", "hello").rdf_uri, page("fr", "bonjour").rdf_uri
    assert_equal page("en", "hi").rdf_uri, page("fr", "salut").rdf_uri
  end

  test "a missing counterpart keeps its independent extraction while other rows resolve" do
    run = discover(fr: %w[bonjour], en: %w[hello hi])
    extract("fr", "bonjour")
    extract("en", "hello")
    extract("en", "hi", date: "2027-03-02T20:00:00-05:00")
    assert_equal "imported_with_issues", reconcile(run).status
    assert_equal 3, @site.webpages.event_pages.count
    assert_equal 3, @site.webpages.event_pages.distinct.count(:rdf_uri)
    assert page("en", "hi").statements.exists?
    assert_empty @site.resource_list_exclusions
  end

  test "a broken URI DSL cannot discard successfully extracted Event links" do
    @site.sources.joins(:property).where(properties: { label: "URI List" }).update_all(algorithm_value: "ruby=raise 'Bad correspondence key'")
    assert_raises(ResourceLists::CoordinatedRefresh::Invalid) { discover }
    assert_equal 4, @site.webpages.event_pages.count
    assert_enqueued_jobs 4, only: RefreshWebpageJob
    extract("en", "hello")
    assert page("en", "hello").statements.exists?
    assert_empty @site.resource_list_exclusions
  end

end
