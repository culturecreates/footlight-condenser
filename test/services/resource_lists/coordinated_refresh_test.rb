require "test_helper"

class ResourceLists::CoordinatedRefreshTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  self.fixture_table_names = []

  setup do
    @original_queue_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    @website = Website.create!(name: "Sitemap calendar", seedurl: "sitemap-calendar", default_language: "fr",
      graph_name: "https://example.org/graph", distillator_mode: "shadow")
    @list_class = RdfsClass.create!(name: "ResourceList")
    @event_class = RdfsClass.find_or_create_by!(name: "Event")
    @properties = ResourceLists::GroupTest::REQUIRED_LABELS.to_h do |label|
      [label, Property.create!(rdfs_class: @list_class, label: label, uri: "urn:list:#{label.parameterize}")]
    end
    @fr = add_list("fr")
    @en = add_list("en")
    @website.update!(resource_list_refresh_plan: plan, auto_pair_events: true, exclude_past_events: true)
    @probe = mock("dates probe")
    clear_enqueued_jobs
  end

  teardown do
    ActiveJob::Base.queue_adapter = @original_queue_adapter
  end

  def add_list(language)
    page = @website.webpages.create!(url: "https://example.org/#{language}/sitemap.xml",
      rdf_uri: "urn:list:#{language}", language: language, rdfs_class: @list_class)
    algorithms = { "RDF Class" => "manual=Event", "Webpage URL List" => "xpath=//loc",
      "URI List" => 'xpath=//loc;ruby=$array.map { |url| "footlight:sitemap-calendar_#{url.split("/").last}" }' }
    @properties.each do |label, property|
      source = @website.sources.create!(property: property, language: language, selected: true,
        algorithm_value: algorithms.fetch(label))
      page.statements.create!(source: source, selected_individual: true, status: "ok",
        cache: label == "RDF Class" ? "Event" : '["last-good"]')
    end
    page
  end

  def plan
    [@fr, @en].compact.to_h { |page| [page.id.to_s, { "mode" => "single" }] }
  end

  def event_url(language, key)
    "https://example.org/#{language}/#{key}"
  end

  def response(url, body)
    { status: :ok, body: body, raw_body: body, final_url: url, http_code: 200,
      headers: { content_type: "text/xml" }, redirect_chain: [], fetch_path: "native",
      wringer: { signals: { network_status: "ok", content_type: "xml" }, hints: [] }, duration_ms: 1 }
  end

  def capture(fr: %w[a b], en: %w[b a])
    { @fr => fr, @en => en }.each do |page, keys|
      next unless page && @website.active_resource_list_language?(page.language)
      body = "<urlset>#{keys.map { |key| "<url><loc>#{event_url(page.language, key)}</loc></url>" }.join}</urlset>"
      Distillator::FetchService.expects(:fetch_result).once.with { |**args| args[:url] == page.url && args[:mode].nil? }
        .returns(response(page.url, body))
    end
  end

  def probe(dates = {}, past: false)
    dates.each do |(language, key), value|
      @probe.expects(:call).with do |website:, candidate:|
        website.id == @website.id && candidate.discovered_url == event_url(language, key)
      end.returns(ResourceLists::EventDatesProbe::Result.new(status: value.empty? ? "undated" : "dated",
        dates: value, evidence: { "proof" => "successful extraction", "past_event" => (past ? { "kind" => "site_past_event_marker" } : nil) }))
    end
  end

  def refresh
    ResourceLists::CoordinatedRefresh.call(website: @website, probe: @probe)
  end

  def good_dates
    %w[fr en].product(%w[a b]).to_h { |pair| [pair, ["2026-12-20T20:00:00-05:00"]] }
  end

  # Mode changes replace the single persisted Date-evidence row per URL.
  # Record the actual rechecks instead of accumulating one-shot Mocha
  # expectations across several refreshes and configuration fingerprints.
  def install_recording_probe(dates, past_key: nil)
    calls = []
    website_id = @website.id
    @probe = Object.new
    @probe.define_singleton_method(:call) do |website:, candidate:|
      raise ArgumentError, "Unexpected website" unless website.id == website_id
      key = URI.parse(candidate.discovered_url).path.split("/").last
      value = dates.fetch([candidate.language, key])
      calls << candidate.discovered_url
      ResourceLists::EventDatesProbe::Result.new(
        status: value.empty? ? "undated" : "dated", dates: value,
        evidence: { "proof" => "independent Dates", "past_event" =>
          (key == past_key ? { "kind" => "site_past_event_marker" } : nil) })
    end
    calls
  end

  def assert_probe_urls(calls, urls)
    assert_equal urls.sort, calls.sort
    calls.clear
  end

  test "one to two to one to two languages preserves identities, past exclusions and repeatability" do
    # Retain both ResourceList definitions throughout; the setting determines
    # which language is actively discovered, never which Webpages are deleted.
    dates = good_dates
    calls = install_recording_probe(dates)
    @website.update!(resource_list_language_mode: "single")
    assert_equal "single", @website.reload.resource_list_language_mode
    assert_equal 2, @website.resource_list_refresh_plan.keys.grep(/^[0-9]+$/).size
    capture
    assert_equal "imported", refresh.status
    assert_probe_urls(calls, %w[a b].map { |key| event_url("fr", key) })
    assert_equal 2, @website.webpages.event_pages.count
    assert_equal ["fr"], @website.webpages.event_pages.distinct.pluck(:language)

    original_uris = @website.webpages.event_pages.order(:url).pluck(:url, :rdf_uri).to_h
    @website.update!(resource_list_language_mode: "bilingual")
    capture
    assert_equal "imported", refresh.status
    assert_probe_urls(calls, %w[fr en].product(%w[a b]).map { |lang, key| event_url(lang, key) })
    assert_equal 4, @website.webpages.event_pages.count
    original_uris.each { |url, uri| assert_equal uri, @website.webpages.find_by!(url: url).rdf_uri }
    %w[a b].each do |key|
      assert_equal 1, @website.webpages.event_pages.where(url: [event_url("fr", key), event_url("en", key)]).distinct.count(:rdf_uri)
    end
    identities = @website.webpages.event_pages.order(:url).pluck(:url, :rdf_uri).to_h

    @website.update!(resource_list_language_mode: "single")
    capture
    # The single stored row for each FR URL was overwritten with the
    # bilingual fingerprint; switching back requires rechecking FR Dates.
    assert_equal "imported", refresh.status
    assert_probe_urls(calls, %w[a b].map { |key| event_url("fr", key) })
    assert_equal identities, @website.webpages.event_pages.order(:url).pluck(:url, :rdf_uri).to_h
    assert_equal [event_url("fr", "a"), event_url("fr", "b")], JSON.parse(
      @fr.statements.joins(source: :property).find_by!(properties: { label: "Webpage URL List" }).cache)
    assert_equal [event_url("en", "b"), event_url("en", "a")], JSON.parse(
      @en.statements.joins(source: :property).find_by!(properties: { label: "Webpage URL List" }).cache)

    @website.update!(resource_list_language_mode: "bilingual")
    capture
    # FR was overwritten with the single-language fingerprint, while EN
    # still has current bilingual evidence and does not need refetching.
    assert_equal "imported", refresh.status
    assert_probe_urls(calls, %w[a b].map { |key| event_url("fr", key) })
    assert_equal identities, @website.webpages.event_pages.order(:url).pluck(:url, :rdf_uri).to_h
    previous_statements = @website.webpages.event_pages.joins(:statements).count

    capture
    assert_equal "imported", refresh.status
    assert_probe_urls(calls, [])
    assert_equal identities, @website.webpages.event_pages.order(:url).pluck(:url, :rdf_uri).to_h
    assert_equal previous_statements, @website.webpages.event_pages.joins(:statements).count

    # Unknown Dates are held for review, not grounds to remove an identity.
    @website.resource_list_date_evidences.where(url: event_url("en", "b")).delete_all
    dates[["en", "b"]] = []
    capture
    run = refresh
    assert_probe_urls(calls, [event_url("en", "b")])
    assert_equal "imported_with_issues", run.status
    assert_includes run.details.fetch("held_candidates"), event_url("fr", "b")
    assert_equal identities, @website.webpages.event_pages.order(:url).pluck(:url, :rdf_uri).to_h
    assert_empty @website.resource_list_exclusions

    # A failed fetch must leave both published lists unchanged.
    before = Statement.where(webpage_id: [@fr.id, @en.id]).order(:id).pluck(:id, :cache, :cache_refreshed)
    Distillator::FetchService.expects(:fetch_result).once.returns(
      response(@fr.url, "<urlset/>").merge(status: :abort, http_code: 503))
    assert_raises(ResourceLists::CoordinatedRefresh::Invalid) { refresh }
    assert_equal before, Statement.where(webpage_id: [@fr.id, @en.id]).order(:id).pluck(:id, :cache, :cache_refreshed)
    assert_equal identities, @website.webpages.event_pages.order(:url).pluck(:url, :rdf_uri).to_h
  end

  test "numbered dynamic RL and shortcut DSL pair, exclude proven past, reverse language mode and replay" do
    # Make each URL a valid numbered-page start before validating the plan.
    [@fr, @en].each { |page| page.update!(url: "https://example.org/#{page.language}/events?page=1") }
    @website.update!(resource_list_refresh_plan: [@fr, @en].to_h { |page|
      [page.id.to_s, { "mode" => "numbered", "page_parameter" => "page",
        "next_xpath" => "//a[@rel='next']/@href",
        "terminal_xpath" => "//button[@aria-label='Next'][@disabled]", "max_pages" => 3 }] },
      resource_list_language_mode: "bilingual")
    [@fr, @en].each do |page|
      page.statements.joins(source: :property).where(properties: { label: "Webpage URL List" }).first!
        .source.update!(algorithm_value: "url_xpath=//article/a/@href")
      page.statements.joins(source: :property).where(properties: { label: "URI List" }).first!
        .source.update!(algorithm_value: '%%RL-URL%%;uri="footlight"')
    end
    capture_pages = lambda do |single: false|
      [@fr, @en].each do |page|
        next if single && page.language != @website.default_language
        per_page = page.language == "fr" ? [%w[a], %w[b old]] : [%w[b], %w[a old]]
        per_page.each_with_index do |keys, index|
          page_number = index + 1
          url = "https://example.org/#{page.language}/events?page=#{page_number}"
          rows = keys.map { |key| "<article><a href='#{event_url(page.language, key)}'>Event</a></article>" }.join
          nav = page_number == 1 ? "<a rel='next' href='?page=2'>Next</a>" :
            "<button aria-label='Next' disabled='disabled'>End</button>"
          html = "<html><body>#{rows}#{nav}</body></html>"
          Distillator::FetchService.expects(:fetch_result).once.with { |**args| args[:url] == url }
            .returns(response(url, html))
        end
      end
    end
    dates = good_dates.merge(%w[fr en].to_h { |lang| [[lang, "old"], []] })
    calls = install_recording_probe(dates, past_key: "old")

    capture_pages.call
    run = refresh
    assert_probe_urls(calls, %w[fr en].product(%w[a b old]).map { |lang, key| event_url(lang, key) })
    assert_equal "imported", run.status
    assert_equal 4, @website.webpages.event_pages.count
    assert_equal 2, @website.resource_list_exclusions.count
    assert_equal [event_url("fr", "a"), event_url("fr", "b")], JSON.parse(
      @fr.statements.joins(source: :property).find_by!(properties: { label: "Webpage URL List" }).cache)
    assert_equal [event_url("en", "b"), event_url("en", "a")], JSON.parse(
      @en.statements.joins(source: :property).find_by!(properties: { label: "Webpage URL List" }).cache)
    %w[a b].each do |key|
      pages = @website.webpages.event_pages.where(url: [event_url("fr", key), event_url("en", key)])
      assert_equal 2, pages.count
      assert_equal 1, pages.distinct.count(:rdf_uri)
    end
    identities = @website.webpages.event_pages.order(:url).pluck(:url, :rdf_uri).to_h

    @website.update!(resource_list_language_mode: "single")
    capture_pages.call(single: true)
    assert_equal "imported", refresh.status
    assert_probe_urls(calls, %w[a b old].map { |key| event_url("fr", key) })
    assert_equal identities, @website.webpages.event_pages.order(:url).pluck(:url, :rdf_uri).to_h
    assert_equal 2, @website.resource_list_refresh_plan.keys.grep(/^[0-9]+$/).size

    @website.update!(resource_list_language_mode: "bilingual")
    capture_pages.call
    # FR's evidence and exclusion receipt were overwritten by the single
    # fingerprint; EN's bilingual receipt remains current.
    assert_equal "imported", refresh.status
    assert_probe_urls(calls, %w[a b old].map { |key| event_url("fr", key) })
    assert_equal identities, @website.webpages.event_pages.order(:url).pluck(:url, :rdf_uri).to_h

    capture_pages.call
    assert_equal "imported", refresh.status
    assert_probe_urls(calls, [])
    assert_equal 2, @website.resource_list_exclusions.count
    assert_equal identities, @website.webpages.event_pages.order(:url).pluck(:url, :rdf_uri).to_h
  end

  test "out of order languages create one shared identity per pair and publish aligned lists atomically" do
    capture
    probe(good_dates)
    assert_difference("Webpage.event_pages.count", 4) { assert_equal "imported", refresh.status }
    pages = @website.webpages.event_pages.to_a
    %w[a b].each do |key|
      pair = pages.select { |page| page.url.end_with?("/#{key}") }
      assert_equal %w[en fr], pair.map(&:language).sort
      assert_equal 1, pair.map(&:rdf_uri).uniq.size
    end
    assert_equal 4, enqueued_jobs.count { |job| job[:job] == RefreshWebpageJob }
    assert_equal [event_url("fr", "a"), event_url("fr", "b")], JSON.parse(@fr.statements.joins(source: :property)
      .find_by!(properties: { label: "Webpage URL List" }).cache)
  end

  test "repeated import is idempotent and preserves stored identities and statements" do
    capture
    probe(good_dates)
    refresh
    capture
    @probe.expects(:call).never
    refresh
    assert_equal 4, @website.webpages.event_pages.count
    assert_equal 2, @website.resource_list_refresh_runs.where(status: "imported").count
    assert_equal [], @website.resource_list_refresh_runs.order(:id).last.details.fetch("created_webpage_ids")
  end

  test "undated XML pages leave small receipts and do not return on subsequent refreshes" do
    dates = good_dates.transform_values { [] }
    capture
    probe(dates, past: true)
    assert_no_difference("Webpage.event_pages.count") { refresh }
    assert_equal 4, @website.resource_list_exclusions.count
    capture
    @probe.expects(:call).never
    refresh
    assert_equal 4, @website.resource_list_exclusions.count
    assert_equal [], JSON.parse(@fr.statements.joins(source: :property)
      .find_by!(properties: { label: "Webpage URL List" }).cache)
  end

  test "expired exclusions are rechecked and a returned dated event becomes importable" do
    capture
    probe(good_dates.transform_values { [] }, past: true)
    refresh
    @website.resource_list_exclusions.update_all(retry_at: 1.minute.ago)
    capture
    probe(good_dates)
    assert_difference("Webpage.event_pages.count", 4) { refresh }
    assert_empty @website.resource_list_exclusions
  end

  test "a failing shard preserves all last good lists and creates no pages or exclusions" do
    before = Statement.order(:id).pluck(:cache, :cache_refreshed)
    Distillator::FetchService.expects(:fetch_result).once.returns(response(@fr.url, "<urlset/>").merge(status: :abort, http_code: 503))
    @probe.expects(:call).never
    assert_raises(ResourceLists::CoordinatedRefresh::Invalid) { refresh }
    assert_equal before, Statement.order(:id).pluck(:cache, :cache_refreshed)
    assert_empty @website.webpages.event_pages
    assert_empty @website.resource_list_exclusions
    assert_equal "failed", @website.resource_list_refresh_runs.last.status
  end

  test "date disagreement holds only the affected pair and never creates a page exclusion" do
    capture
    dates = good_dates.merge(["en", "b"] => ["2026-12-21T20:00:00-05:00"])
    probe(dates)
    run = refresh
    assert_equal "imported_with_issues", run.status
    assert_equal 2, @website.webpages.event_pages.count
    assert_equal %w[fr en].map { |lang| event_url(lang, "b") }.sort, run.details.fetch("held_candidates").keys.sort
    assert_empty @website.resource_list_exclusions
  end

  test "an existing identity conflict rolls back earlier missing-page creations and exclusions" do
    conflicting = @website.webpages.create!(url: event_url("en", "b"), language: "en", rdfs_class: @event_class,
      rdf_uri: "urn:old:identity")
    capture
    probe(good_dates)
    before = Statement.order(:id).pluck(:cache)
    assert_no_difference("Webpage.count") do
      assert_raises(ResourceLists::CoordinatedRefresh::Invalid) { refresh }
    end
    assert_equal before, Statement.order(:id).pluck(:cache)
    assert_equal "urn:old:identity", conflicting.reload.rdf_uri
    assert_empty @website.resource_list_exclusions
  end

  test "missing counterpart is added under the existing exact RDF identity" do
    existing = @website.webpages.create!(url: event_url("fr", "a"), language: "fr", rdfs_class: @event_class,
      rdf_uri: "footlight:sitemap-calendar_a")
    capture
    probe(good_dates)
    refresh
    assert_equal existing.rdf_uri, @website.webpages.find_by!(url: event_url("en", "a")).rdf_uri
    assert_equal "footlight:sitemap-calendar_a", existing.reload.rdf_uri
  end

  test "foreign RDF ownership blocks import" do
    foreign = Website.create!(name: "Foreign", seedurl: "foreign", graph_name: "https://example.org/other")
    foreign.webpages.create!(url: "https://example.org/foreign", language: "en", rdfs_class: @event_class,
      rdf_uri: "http://kg.footlight.io/resource/sitemap-calendar_a")
    capture
    probe(good_dates)
    assert_raises(ResourceLists::CoordinatedRefresh::Invalid) { refresh }
    assert_empty @website.webpages.event_pages
  end

  test "existing undated pages are archived and their statements are preserved" do
    existing = @website.webpages.create!(url: event_url("fr", "a"), language: "fr", rdfs_class: @event_class,
      rdf_uri: "footlight:sitemap-calendar_a")
    capture
    probe(good_dates.transform_values { [] }, past: true)
    assert_no_difference("Webpage.count") { refresh }
    assert existing.reload.archive_date < Time.current
    assert @website.resource_list_exclusions.exists?(url: existing.url)
    existing.destroy!
    capture
    @probe.expects(:call).never
    assert_no_difference("Webpage.count") { refresh }
  end

  test "an interrupted receipt is failed on the next lock-owning execution" do
    old = @website.resource_list_refresh_runs.create!
    capture
    probe(good_dates)
    refresh
    assert_equal "failed", old.reload.status
    assert_match(/interrupted/, old.error_message)
  end

  test "large manifests resume date evidence without publishing a partial inventory" do
    capture
    probe(good_dates.select { |(language, _key), _value| language == "fr" })
    ResourceLists::CoordinatedRefresh.any_instance.expects(:probe_budget_exhausted?).times(3).returns(false, false, true)
    before = Statement.order(:id).pluck(:cache)
    assert_no_difference("Webpage.event_pages.count") do
      assert_equal "awaiting_dates", refresh.status
    end
    assert_equal before, Statement.order(:id).pluck(:cache)
    assert_equal 2, @website.resource_list_date_evidences.count
    assert_enqueued_jobs 1, only: CoordinatedResourceListRefreshJob
    capture
    probe(good_dates.select { |(language, _key), _value| language == "en" })
    ResourceLists::CoordinatedRefresh.any_instance.stubs(:probe_budget_exhausted?).returns(false)
    assert_difference("Webpage.event_pages.count", 4) { assert_equal "imported", refresh.status }
    assert_equal 4, @website.resource_list_date_evidences.count
  end

  test "a saved unpair decision blocks automatic association" do
    @website.pairing_review_decisions.create!(en_url: event_url("en", "a"), action: "unpair", reviewer: "reviewer")
    capture
    probe(good_dates)
    assert_raises(ResourceLists::CoordinatedRefresh::Invalid) { refresh }
    assert_empty @website.webpages.event_pages
  end

  test "missing Dates and identical past archive dates never exclude or archive pages" do
    archive_date = 1.year.ago.floor(6)
    pages = %w[fr en].map do |lang|
      @website.webpages.create!(url: event_url(lang, "a"), language: lang, rdfs_class: @event_class,
        rdf_uri: "footlight:sitemap-calendar_a", archive_date: archive_date)
    end
    before = pages.map(&:archive_date)
    capture
    probe(good_dates.transform_values { [] })
    run = refresh
    assert_equal "imported_with_issues", run.status
    assert_equal 4, run.details.fetch("held_candidates").size
    assert_empty @website.resource_list_exclusions
    assert_equal before, pages.map { |page| page.reload.archive_date }
    assert_equal [event_url("fr", "a"), event_url("fr", "b")], JSON.parse(@fr.statements.joins(source: :property)
      .find_by!(properties: { label: "Webpage URL List" }).cache)
  end

  test "an already paired identity is preserved when new proposal keys differ" do
    %w[fr en].each do |language|
      @website.webpages.create!(url: event_url(language, "a"), language: language, rdfs_class: @event_class,
        rdf_uri: "urn:preserved:pair")
    end
    capture
    probe(good_dates)
    refresh
    assert_equal ["urn:preserved:pair"], @website.webpages.where(url: %w[fr en].map { |lang| event_url(lang, "a") }).distinct.pluck(:rdf_uri)
  end

  test "transition reconciliation validates the saved manifest without bypassing coordinated admission" do
    capture
    probe(good_dates)
    refresh
    urls = [event_url("fr", "a"), event_url("fr", "b")]
    keys = %w[a b].map { |key| "footlight:sitemap-calendar_#{key}" }
    expected = { website_id: @website.id, contents_digest: Distillator::TransitionEventInventory.list_digest(urls, keys) }
    ResourceLists::CoordinatedRefresh.expects(:call).never
    assert_equal [], AddWebpagesJob.perform_now(@fr.id, selected_only: true, refresh_new: false, expected_discovery: expected)
    @website.webpages.find_by!(url: event_url("fr", "a")).destroy!
    assert_raises(AddWebpagesJob::InvalidResourceListError) do
      AddWebpagesJob.perform_now(@fr.id, selected_only: true, refresh_new: false, expected_discovery: expected)
    end
    refute @website.webpages.exists?(url: event_url("fr", "a"))
  end

  test "unconfigured websites preserve their pre-feature transition configuration fingerprint" do
    site = Website.create!(name: "Existing configuration", seedurl: "existing-configuration", graph_name: "https://example.org/existing")
    old_attributes = site.attributes.except("resource_list_refresh_plan", "auto_pair_events", "exclude_past_events")
    site.stubs(:attributes).returns(old_attributes)
    previous = Distillator::TransitionFingerprint.configuration(site)
    site.unstub(:attributes)
    assert_equal previous, Distillator::TransitionFingerprint.configuration(site)
    site.auto_pair_events = true
    refute_equal previous, Distillator::TransitionFingerprint.configuration(site)
  end

  test "direct refresh and Statement refresh share the atomic publisher and keep capture receipts" do
    @probe = ResourceLists::EventDatesProbe
    capture
    probe(good_dates)
    assert_equal [], Distillator::RefreshRunner.call(webpage: @fr, refresh_helper: ApplicationController.helpers)
    statement = @fr.statements.joins(source: :property).find_by!(properties: { label: "Webpage URL List" })
    assert_equal "saved", statement.fetch_provenance.dig("saved", "result")
    assert_equal @website.resource_list_refresh_runs.last.id, statement.fetch_provenance.dig("saved", "resource_list_refresh_run_id")
    capture
    result = ApplicationController.helpers.refresh_statement_helper(statement)
    assert result[:saved], result.inspect
    assert_equal [event_url("fr", "a"), event_url("fr", "b")], result[:data]
  end
  test "equal Dates cannot override contradictory declared language counterparts" do
    capture(fr: ["a"], en: ["a"])
    %w[fr en].each do |language|
      opposite = language == "fr" ? "en" : "fr"
      @probe.expects(:call).with { |website:, candidate:| candidate.language == language }.returns(
        ResourceLists::EventDatesProbe::Result.new(status: "dated", dates: ["2027-01-01T20:00:00-05:00"],
          evidence: { language_links: { valid: true, alternates: { opposite => [event_url(opposite, "wrong")] } } }))
    end
    run = refresh
    assert_equal "imported_with_issues", run.status
    assert_empty @website.webpages.event_pages
    assert_equal 2, run.details.fetch("held_candidates").size
    assert_empty @website.resource_list_exclusions
  end

  test "reciprocal own-page language relationships corroborate matching Dates" do
    capture(fr: ["a"], en: ["a"])
    %w[fr en].each do |language|
      opposite = language == "fr" ? "en" : "fr"
      @probe.expects(:call).with { |website:, candidate:| candidate.language == language }.returns(
        ResourceLists::EventDatesProbe::Result.new(status: "dated", dates: ["2027-01-01T20:00:00-05:00"],
          evidence: { language_links: { valid: true, alternates: { opposite => [event_url(opposite, "a")] } } }))
    end
    assert_equal "imported", refresh.status
    assert_equal 2, @website.webpages.event_pages.count
    assert_equal 1, @website.webpages.event_pages.distinct.count(:rdf_uri)
  end

end
