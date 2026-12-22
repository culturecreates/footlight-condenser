require "test_helper"

class ResourceLists::CoordinatedRefreshTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  self.fixture_table_names = []

  setup do
    # Keep independent Date-evidence writes and the final in-transaction
    # admission check on the same clock. Expiry/retry boundaries are exercised
    # through explicit checked_at/retry_at fixture values, not elapsed wall time.
    # Anchor the clock before the fixed future Event Dates in this suite.
    # Freezing today's clock alone lets those fixtures become historical.
    travel_to Time.zone.local(2026, 12, 10, 12)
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

  def assert_acquired_without_association(scope = @website.webpages.event_pages)
    assert scope.exists?, "Eligible Event URLs must be retained for normal extraction"
    assert_equal scope.count, scope.where(resource_list_identity_pending: true).count
    assert_equal scope.count, scope.distinct.count(:rdf_uri), "An uncertain proposal must not merge acquisition identities"
    assert_empty scope.resolved_identity
  end

  def assert_probe_urls(calls, urls)
    assert_equal urls.sort, calls.sort
    calls.clear
  end

  test "bilingual ResourceLists can exclude past events without enabling pairing" do
    @website.update!(auto_pair_events: false, resource_list_language_mode: "bilingual")
    assert @website.valid?
    assert @website.exclude_past_events?
    refute @website.auto_pair_events?
    ResourceLists::PairingComparison.expects(:for_audit).never

    capture
    probe(good_dates)
    run = refresh
    assert_equal "imported", run.status
    assert_equal 4, @website.webpages.event_pages.count
    assert_empty @website.resource_list_exclusions
  end

  test "pairing OFF cannot reuse a past receipt against an established sibling's selected future Dates" do
    @website.update!(auto_pair_events: false)
    fr = @website.webpages.create!(url: event_url("fr", "a"), language: "fr",
      rdfs_class: @event_class, rdf_uri: "footlight:established-current")
    en = @website.webpages.create!(url: event_url("en", "a"), language: "en",
      rdfs_class: @event_class, rdf_uri: fr.rdf_uri)
    property = Property.create!(rdfs_class: @event_class, label: "Dates", uri: "urn:established:dates")
    source = @website.sources.create!(property: property, language: "en", selected: true, algorithm_value: "xpath=//time")
    statement = en.statements.create!(source: source, cache: JSON.generate(good_dates.fetch(["en", "a"])),
      selected_individual: true, manual: true, status: "ok")
    original_dates = statement.attributes
    original_archive = fr.archive_date
    receipt = @website.resource_list_exclusions.create!(url: fr.url, language: "fr", reason: "past_event",
      configuration_digest: ResourceLists::DiscoveryConfiguration.digest(@website),
      checked_at: 1.hour.ago, retry_at: 6.days.from_now, evidence: { "past_event" => { "kind" => "site_past_event_marker" } })
    ResourceLists::PairingComparison.expects(:for_audit).never
    capture
    probe(good_dates.except(["fr", "a"]))
    run = refresh

    assert_equal "imported_with_issues", run.status, run.error_message
    assert_match(/future Dates/, run.details.fetch("held_candidates").fetch(fr.url))
    assert_empty run.details.fetch("excluded_urls")
    assert_equal original_archive, fr.reload.archive_date
    assert_equal original_dates, statement.reload.attributes
    assert_equal fr.rdf_uri, en.reload.rdf_uri
    assert receipt.reload.retry_at <= Time.current, "Retain the receipt for audit but stop authorizing suppression"
    assert_enqueued_with(job: RefreshWebpageJob, args: [fr.id])
    assert_equal 2, @website.webpages.event_pages.resolved_identity.where(url: %w[fr en].map { |lang| event_url(lang, "b") }).count,
      "An unrelated Event must progress despite the lifecycle hold"
  end

  test "strict verification permits bilingual discovery without automatic pairing" do
    @website.update!(pairing_verification_mode: "strict", auto_pair_events: false,
      resource_list_language_mode: "bilingual")
    assert @website.valid?
    ResourceLists::StoredPairingAudit.expects(:from_snapshot).never
    ResourceLists::PairingComparison.expects(:for_audit).never

    capture
    probe(good_dates)
    run = refresh
    assert_equal "imported", run.status
    assert_equal 4, @website.webpages.event_pages.count
    assert_equal %w[en fr], @website.webpages.event_pages.distinct.pluck(:language).sort
    assert_nil run.details["reconciliation"]
    assert_empty @website.resource_list_exclusions
    [@fr, @en].each do |list|
      urls = JSON.parse(list.statements.joins(source: :property)
        .find_by!(properties: { label: "Webpage URL List" }).reload.cache)
      assert_equal 2, urls.length
      assert urls.all? { |url| url.include?("/#{list.language}/") }
    end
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
    Distillator::FetchService.expects(:fetch_result).twice.returns(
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
    assert_equal 6, @website.webpages.event_pages.count
    assert_equal 4, @website.webpages.event_pages.active.count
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

  test "explicit ResourceList keys pair without any Event Sources or Date probes" do
    @website.update!(exclude_past_events: false)
    assert_empty @website.sources.joins(:property).where(properties: { rdfs_class_id: @event_class.id })
    @probe.expects(:call).never
    capture
    run = refresh
    assert_equal "imported", run.status, run.error_message
    assert_equal 4, @website.webpages.event_pages.count
    assert_equal 2, @website.webpages.event_pages.distinct.count(:rdf_uri)
    assert_equal 4, enqueued_jobs.count { |job| job[:job] == RefreshWebpageJob }
    assert_empty @website.resource_list_date_evidences
    assert_empty run.details.fetch("held_candidates")
  end

  test "language Sources may be configured after keyed pairing without reminting or rewriting Statements" do
    @website.update!(exclude_past_events: false)
    @probe.expects(:call).never
    capture
    assert_equal "imported", refresh.status

    before_pages = @website.webpages.event_pages.order(:id).pluck(:id, :url, :rdf_uri, :language)
    title = Property.create!(rdfs_class: @event_class, label: "Title", uri: "urn:event:title")
    %w[fr en].each do |language|
      source = @website.sources.create!(property: title, language: language, selected: true,
        algorithm_value: "xpath=//h1/text()")
      @website.webpages.event_pages.where(language: language).each do |page|
        page.statements.create!(source: source, status: "ok", selected_individual: true,
          cache: "Title #{language} #{page.url.split('/').last}", manual: true)
      end
    end
    before_statements = Statement.joins(:webpage).where(webpages: { website_id: @website.id })
      .where(webpage_id: @website.webpages.event_pages.select(:id))
      .order(:id).pluck(:id, :webpage_id, :source_id, :cache, :manual, :selected_individual)

    capture
    assert_equal "imported", refresh.status
    assert_equal before_pages, @website.webpages.event_pages.order(:id).pluck(:id, :url, :rdf_uri, :language)
    after_statements = Statement.joins(:webpage).where(webpages: { website_id: @website.id })
      .where(webpage_id: @website.webpages.event_pages.select(:id))
      .order(:id).pluck(:id, :webpage_id, :source_id, :cache, :manual, :selected_individual)
    assert_equal before_statements, after_statements
    assert_equal 2, @website.webpages.event_pages.distinct.count(:rdf_uri)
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

  test "historical exclusion without pairing needs no pairing audit or manual pairing review" do
    @website.update!(auto_pair_events: false)
    ResourceLists::StoredPairingAudit.expects(:from_snapshot).never
    ResourceLists::PairingComparison.expects(:for_audit).never
    capture
    probe(good_dates.transform_values { [] }, past: true)
    result = refresh
    assert_equal "imported", result.status
    assert_equal 4, @website.resource_list_exclusions.count
    assert_equal 0, @website.webpages.event_pages.active.count
    assert_nil result.details["reconciliation"]
    assert_empty @website.pairing_review_decisions
  end

  test "exclusion-only refresh does not require or invoke bilingual pairing audits" do
    @website.update!(auto_pair_events: false, resource_list_language_mode: "single",
      default_language: "fr", exclude_past_events: true)
    ResourceLists::StoredPairingAudit.expects(:from_snapshot).never
    ResourceLists::PairingComparison.expects(:for_audit).never
    capture
    probe({ ["fr", "a"] => ["2026-12-20T20:00:00-05:00"],
      ["fr", "b"] => ["2026-12-20T20:00:00-05:00"] })
    run = refresh
    assert_equal "imported", run.status
    assert_equal 2, @website.webpages.event_pages.count
    assert_empty @website.resource_list_exclusions
    assert_nil run.details["reconciliation"]
  end

  test "undated XML pages leave small receipts and do not return on subsequent refreshes" do
    dates = good_dates.transform_values { [] }
    capture
    probe(dates, past: true)
    assert_difference("Webpage.event_pages.count", 4) { refresh }
    assert_equal 0, @website.webpages.event_pages.active.count
    assert_equal 4, @website.resource_list_exclusions.count
    capture
    @probe.expects(:call).never
    refresh
    assert_equal 4, @website.resource_list_exclusions.count
    assert_equal [], JSON.parse(@fr.statements.joins(source: :property)
      .find_by!(properties: { label: "Webpage URL List" }).cache)
  end

  test "cold historical exclusion, warm reuse, deleted URL reappearance, and future recovery" do
    @website.update!(auto_pair_events: false, resource_list_language_mode: "single", default_language: "fr")
    # Historical-only import must not require or invoke the pairing engine.
    ResourceLists::PairingComparison.expects(:for_audit).never
    dates = { ["fr", "a"] => [], ["fr", "b"] => [] }
    calls = install_recording_probe(dates, past_key: "a")
    old_url, unknown_url = event_url("fr", "a"), event_url("fr", "b")

    # Cold: the real ResourceList importer must distinguish a publisher past
    # marker from an equally undated page with no positive past evidence.
    capture
    cold = refresh
    assert_equal "imported_with_issues", cold.status
    assert_equal [old_url, unknown_url], calls.sort
    receipt = @website.resource_list_exclusions.find_by!(url: old_url)
    assert_equal "past_event", receipt.reason
    assert receipt.evidence["past_event"].present?
    assert @website.webpages.event_pages.find_by!(url: old_url).archive_date.past?
    assert_not @website.resource_list_exclusions.exists?(url: unknown_url)
    assert @website.webpages.event_pages.find_by!(url: unknown_url).resource_list_identity_pending?
    published = JSON.parse(@fr.statements.joins(source: :property).find_by!(
      properties: { label: "Webpage URL List" }).cache)
    assert_not_includes published, old_url
    assert_includes published, unknown_url

    # Warm: all positive receipts and current unknown-Date observations are
    # reused. Re-reading the unchanged XML must not re-probe Event pages.
    calls.clear
    before = @website.webpages.event_pages.count
    checked_at = receipt.checked_at
    capture
    assert_equal "imported_with_issues", refresh.status
    assert_empty calls
    assert_equal before, @website.webpages.event_pages.count
    assert_equal checked_at, receipt.reload.checked_at
    assert_not @website.resource_list_exclusions.exists?(url: unknown_url)

    # Even when an old page was removed from the disposable DB, a still-valid
    # receipt must prevent the XML feed from recreating that URL.
    @website.webpages.event_pages.find_by!(url: old_url).destroy!
    capture
    refresh
    assert_empty calls
    assert_not @website.webpages.exists?(url: old_url)

    # Deliberate source-change simulation: after the receipt expires, the
    # publisher no longer marks the event as past and supplies future Dates.
    # A synthetic response exercises recovery, not independent live evidence.
    dates[["fr", "a"]] = [1.year.from_now.iso8601]
    receipt.update!(retry_at: 1.minute.ago)
    # A positive past marker must disappear when publisher evidence changes.
    # Otherwise the importer must hold conflicting past/future claims.
    calls = install_recording_probe(dates)
    capture
    assert_equal "imported_with_issues", refresh.status
    assert_includes calls, old_url
    assert_not @website.resource_list_exclusions.exists?(url: old_url)
    recovered = @website.webpages.event_pages.find_by!(url: old_url)
    assert_not recovered.resource_list_identity_pending?
    assert recovered.archive_date.nil? || recovered.archive_date.future?
    assert_not @website.resource_list_exclusions.exists?(url: unknown_url)
  end

  test "expired exclusions are rechecked and a returned dated event becomes importable" do
    capture
    probe(good_dates.transform_values { [] }, past: true)
    refresh
    @website.resource_list_exclusions.update_all(retry_at: 1.minute.ago)
    capture
    probe(good_dates)
    assert_no_difference("Webpage.event_pages.count") { refresh }
    assert_equal 4, @website.webpages.event_pages.active.resolved_identity.count
    assert_empty @website.resource_list_exclusions
  end

  test "a failing shard preserves all last good lists and creates no pages or exclusions" do
    before = Statement.order(:id).pluck(:cache, :cache_refreshed)
    Distillator::FetchService.expects(:fetch_result).twice.returns(response(@fr.url, "<urlset/>").merge(status: :abort, http_code: 503))
    @probe.expects(:call).never
    assert_raises(ResourceLists::CoordinatedRefresh::Invalid) { refresh }
    assert_equal before, Statement.order(:id).pluck(:cache, :cache_refreshed)
    assert_empty @website.webpages.event_pages
    assert_empty @website.resource_list_exclusions
    assert_equal "failed", @website.resource_list_refresh_runs.last.status
  end

  test "partial XML capture keeps independently acquired URLs without historical exclusions" do
    body = "<urlset><url><loc>#{event_url("fr", "a")}</loc></url></urlset>"
    Distillator::FetchService.expects(:fetch_result).once.with { |**args| args[:url] == @fr.url }
      .returns(response(@fr.url, body))
    Distillator::FetchService.expects(:fetch_result).once.with { |**args| args[:url] == @en.url }
      .returns(response(@en.url, "").merge(status: :abort, http_code: 503))
    @probe.expects(:call).never

    assert_raises(ResourceLists::CoordinatedRefresh::Invalid) { refresh }
    assert @website.webpages.event_pages.exists?(url: event_url("fr", "a"))
    assert_empty @website.resource_list_exclusions
    assert_equal "failed", @website.resource_list_refresh_runs.last.status
    assert_equal 1, enqueued_jobs.count { |job| job[:job] == RefreshWebpageJob }
  end

  test "independent Date disagreement is QA evidence, not a keyed pairing veto" do
    capture
    dates = good_dates.merge(["en", "b"] => ["2026-12-21T20:00:00-05:00"])
    probe(dates)
    run = refresh
    assert_equal "imported", run.status
    assert_equal 4, @website.webpages.event_pages.resolved_identity.count
    assert_equal 2, @website.webpages.event_pages.distinct.count(:rdf_uri)
    assert_empty run.details.fetch("held_candidates")
    assert_equal %w[fr en].map { |lang| event_url(lang, "b") }.sort, run.details.fetch("pairing_warnings").keys.sort
    assert_empty @website.resource_list_exclusions
  end

  test "conflicting established identities stay held while unrelated valid pairs import" do
    en = @website.webpages.create!(url: event_url("en", "b"), language: "en", rdfs_class: @event_class, rdf_uri: "urn:old:en")
    fr = @website.webpages.create!(url: event_url("fr", "b"), language: "fr", rdfs_class: @event_class, rdf_uri: "urn:old:fr")
    capture
    probe(good_dates)
    run = nil
    assert_difference("Webpage.count", 2) { run = refresh }
    assert_equal "imported_with_issues", run.status
    assert_equal [en.url, fr.url].sort, run.details.fetch("held_candidates").keys.sort
    assert_equal "urn:old:en", en.reload.rdf_uri
    assert_equal "urn:old:fr", fr.reload.rdf_uri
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
    run = refresh
    assert_equal "imported_with_issues", run.status
    assert_acquired_without_association(@website.webpages.where(url: [event_url("en", "a"), event_url("fr", "a")]))
    assert_equal 2, @website.webpages.event_pages.resolved_identity.count
  end

  test "existing undated pages are archived and their statements are preserved" do
    existing = @website.webpages.create!(url: event_url("fr", "a"), language: "fr", rdfs_class: @event_class,
      rdf_uri: "footlight:sitemap-calendar_a")
    capture
    probe(good_dates.transform_values { [] }, past: true)
    assert_difference("Webpage.count", 3) { refresh }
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

  test "large manifests resume independent Dates probes using the same immutable XML snapshot" do
    capture
    probe(good_dates.select { |(language, _key), _value| language == "fr" })
    ResourceLists::CoordinatedRefresh.any_instance.expects(:probe_budget_exhausted?).times(3).returns(false, false, true)
    before = Statement.order(:id).pluck(:cache)
    pending = nil
    assert_no_difference("Webpage.event_pages.count") do
      pending = refresh
      assert_equal "awaiting_dates", pending.status
    end
    assert_equal before, Statement.order(:id).pluck(:cache)
    assert_equal 2, @website.resource_list_date_evidences.count
    assert_equal "complete_capture", pending.details.dig("snapshot", "status")
    assert_equal 1, enqueued_jobs.count { |job| job[:job] == CoordinatedResourceListRefreshJob }
    assert_equal [@website.id, nil, pending.id],
      enqueued_jobs.find { |job| job[:job] == CoordinatedResourceListRefreshJob }[:args]

    # No second XML fetch. Until the entire population is classified, no
    # full Event Statements are refreshed or published.
    Distillator::FetchService.expects(:fetch_result).never
    probe(good_dates.select { |(language, _key), _value| language == "en" })
    ResourceLists::CoordinatedRefresh.any_instance.stubs(:probe_budget_exhausted?).returns(false)
    completed = nil
    assert_difference("Webpage.event_pages.count", 4) do
      completed = ResourceLists::CoordinatedRefresh.call(website: @website, probe: @probe, reconcile_run_id: pending.id)
    end
    assert_equal pending.id, completed.id
    assert_equal "imported", completed.status
    assert_equal true, completed.details["historical_classification_complete"]
    assert_equal 4, @website.resource_list_date_evidences.count
    assert_equal 4, enqueued_jobs.count { |job| job[:job] == RefreshWebpageJob }
  end

  test "mixed bilingual lifecycle evidence does not suppress normal extraction of a released URL" do
    @website.update!(resource_list_language_mode: "bilingual")
    capture(fr: %w[a], en: %w[a])
    probe({ ["fr", "a"] => [] }, past: true)
    probe({ ["en", "a"] => ["2027-03-01T20:00:00-05:00"] })
    run = refresh
    assert_equal "imported_with_issues", run.status
    assert_empty @website.resource_list_exclusions
    assert_equal 2, @website.webpages.event_pages.count
    assert_equal 2, enqueued_jobs.count { |job| job[:job] == RefreshWebpageJob }
    assert_includes run.details.fetch("held_candidates"), event_url("fr", "a")
    assert_includes run.details.fetch("held_candidates"), event_url("en", "a")
  end

  test "independent historical classification archives only publisher-proven past URLs before ordinary extraction" do
    @website.update!(resource_list_language_mode: "single", auto_pair_events: false, default_language: "fr")
    ResourceLists::PairingComparison.expects(:for_audit).never
    capture(fr: %w[old future unknown broken])
    observations = {
      "old" => ResourceLists::EventDatesProbe::Result.new(status: "undated", dates: [],
        evidence: { past_event: { kind: "site_past_event_marker" } }),
      "future" => ResourceLists::EventDatesProbe::Result.new(status: "dated", dates: ["2027-06-01T20:00:00-04:00"],
        evidence: { past_event: { kind: "site_past_event_marker" } }),
      "unknown" => ResourceLists::EventDatesProbe::Result.new(status: "undated", dates: [], evidence: {})
    }
    observations.each do |key, result|
      ResourceLists::CachedEventDatesProbe.expects(:call).with do |website:, candidate:|
        website.id == @website.id && candidate.discovered_url == event_url("fr", key)
      end.returns(result)
    end
    ResourceLists::CachedEventDatesProbe.expects(:call).with do |website:, candidate:|
      candidate.discovered_url == event_url("fr", "broken")
    end.raises(ArgumentError, "Invalid Event Dates")

    run = ResourceLists::CoordinatedRefresh.call(website: @website)
    assert_equal "imported_with_issues", run.status
    assert_equal true, run.details["historical_classification_complete"]
    assert_equal 4, @website.webpages.event_pages.count
    assert @website.webpages.event_pages.find_by!(url: event_url("fr", "old")).archive_date.past?
    assert_equal [event_url("fr", "old")], @website.resource_list_exclusions.pluck(:url)
    assert_equal 1, run.details.fetch("excluded_urls").size
    assert_equal 3, enqueued_jobs.count { |job| job[:job] == RefreshWebpageJob }
    assert_equal 0, enqueued_jobs.count { |job| job[:job] == CoordinatedResourceListRefreshJob }
    assert_equal "unavailable", @website.resource_list_date_evidences.find_by!(url: event_url("fr", "broken")).status
    assert_equal [event_url("fr", "future"), event_url("fr", "unknown"), event_url("fr", "broken")].sort,
      JSON.parse(@fr.statements.joins(source: :property)
        .find_by!(properties: { label: "Webpage URL List" }).cache).sort
  end

  test "ordinary Event refresh completion does not requeue lifecycle reconciliation" do
    @website.update!(resource_list_language_mode: "single", auto_pair_events: false)
    capture(fr: %w[a], en: [])
    probe({ ["fr", "a"] => ["2027-01-01T20:00:00-05:00"] })
    run = refresh
    assert_equal "imported", run.status
    assert_equal true, run.details["historical_classification_complete"]

    event = @website.webpages.event_pages.find_by!(url: event_url("fr", "a"))
    event.update!(resource_list_refresh_requested_at: Time.current,
      resource_list_extraction_digest: "event-source-fingerprint")
    ResourceLists::DiscoveryConfiguration.stubs(:event_extraction_digest).returns("event-source-fingerprint")
    Distillator::RefreshRunner.expects(:call).once.returns([])
    Distillator::WebpageRemovalCandidate.stubs(:call).returns(
      Distillator::WebpageRemovalCandidate::Result.new(delete: false, reason: :no_delete))
    CoordinatedResourceListRefreshJob.expects(:perform_later).never

    RefreshWebpageJob.perform_now(event.id)
    assert event.reload.resource_list_refreshed_at >= event.resource_list_refresh_requested_at
    assert_equal run.id, @website.resource_list_refresh_runs.order(id: :desc).first.id
  end

  test "missing cached classification evidence is held without fetching or suppressing Event acquisition" do
    @website.update!(resource_list_language_mode: "single", auto_pair_events: false)
    capture(fr: %w[a], en: [])
    ResourceLists::EventDatesProbe.expects(:call).never
    ResourceLists::CachedEventDatesProbe.expects(:call).once.raises(
      ResourceLists::CachedEventDatesProbe::Invalid, "Cached Event HTML unavailable")

    run = ResourceLists::CoordinatedRefresh.call(website: @website)
    assert_equal "imported_with_issues", run.status
    assert_equal "unavailable", @website.resource_list_date_evidences.find_by!(url: event_url("fr", "a")).status
    assert_empty @website.resource_list_exclusions
    assert_equal 1, @website.webpages.event_pages.count
    assert_equal 1, enqueued_jobs.count { |job| job[:job] == RefreshWebpageJob }
  end

  test "a new independent probe retries an old Event extraction pending receipt" do
    @website.update!(resource_list_language_mode: "single", auto_pair_events: false)
    url = event_url("fr", "a")
    @website.resource_list_date_evidences.create!(url: url, language: "fr",
      configuration_digest: ResourceLists::DiscoveryConfiguration.digest(@website),
      checked_at: Time.current, status: "unavailable", dates: [],
      evidence: { issue: "Event extraction pending" })
    capture(fr: %w[a], en: [])
    ResourceLists::CachedEventDatesProbe.expects(:call).once.returns(
      ResourceLists::EventDatesProbe::Result.new(status: "undated", dates: [],
        evidence: { past_event: { kind: "site_past_event_marker" } }))
    run = ResourceLists::CoordinatedRefresh.call(website: @website)
    assert_equal "imported", run.status
    assert_equal 1, @website.resource_list_exclusions.count
    assert_equal "undated", @website.resource_list_date_evidences.find_by!(url: url).status
    assert_empty enqueued_jobs.select { |job| job[:job] == RefreshWebpageJob }
  end

  test "a saved unpair decision blocks automatic association" do
    @website.pairing_review_decisions.create!(en_url: event_url("en", "a"), action: "unpair", reviewer: "reviewer")
    capture
    probe(good_dates)
    run = refresh
    assert_equal "imported_with_issues", run.status
    assert_equal 4, @website.webpages.event_pages.count
    assert_equal 2, @website.webpages.event_pages.resolved_identity.count
    assert_acquired_without_association(@website.webpages.where(url: [event_url("en", "a"), event_url("fr", "a")]))
    assert run.details.fetch("held_candidates").key?(event_url("en", "a"))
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
    # This test checks ResourceList publication, not historical Dates: pairing
    # alone does not require a Date Source or probe.
    @website.update!(exclude_past_events: false)
    ResourceLists::EventDatesProbe.expects(:call).never
    capture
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
    assert_acquired_without_association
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

  def use_ordered_html
    @website.sources.joins(:property).where(properties: { label: "Webpage URL List" }).update_all(algorithm_value: "xpath=//a/@href;ruby=$array.reverse")
    @website.sources.joins(:property).where(properties: { label: "URI List" }).update_all(algorithm_value: '%%RL-URL%%;uri="footlight"')
    @website.update!(resource_list_refresh_plan: {}, resource_list_pairing_mode: "natural", auto_pair_events: true, exclude_past_events: false)
    @date_values = {}
    @probe = Object.new
    values = @date_values
    @probe.define_singleton_method(:call) do |website:, candidate:|
      dates = values.fetch(candidate.discovered_url)
      ResourceLists::EventDatesProbe::Result.new(status: dates.empty? ? "undated" : "dated", dates: dates, evidence: {})
    end
  end

  def use_ordered_explicit_keys
    mapping = { "bonjour" => "one", "hello" => "one", "salut" => "two", "hi" => "two" }
    @website.update!(resource_list_pairing_mode: "keyed")
    @website.sources.joins(:property).where(properties: { label: "URI List" }).update_all(
      algorithm_value: "%%RL-URL%%;ruby=$array.map { |url| \"footlight:sitemap-calendar_\" + #{mapping.inspect}.fetch(url.split('/').last) }")
  end

  def capture_ordered(fr: %w[bonjour salut], en: %w[hello hi])
    { @fr => fr, @en => en }.each do |page, keys|
      next unless @website.active_resource_list_language?(page.language)
      # DSL reversal, not DOM order, defines the array used for correspondence.
      body = "<html><body>#{keys.reverse.map { |key| "<a href='#{event_url(page.language, key)}'>Event</a>" }.join}</body></html>"
      Distillator::FetchService.expects(:fetch_result).once.with { |**args| args[:url] == page.url }.returns(response(page.url, body))
    end
  end

  def unique_ordered_dates
    %w[bonjour hello].each { |key| @date_values[event_url(key == "bonjour" ? "fr" : "en", key)] = ["2027-03-01T20:00:00-05:00"] }
    %w[salut hi].each { |key| @date_values[event_url(key == "salut" ? "fr" : "en", key)] = ["2027-03-02T20:00:00-05:00"] }
  end

  test "normal HTML lists use explicit pairing keys and preserve existing owner" do
    use_ordered_html
    use_ordered_explicit_keys
    unique_ordered_dates
    en = @website.webpages.create!(url: event_url("en", "hello"), language: "en", rdf_uri: "footlight:sitemap-calendar_reviewed-original", rdfs_class: @event_class)
    property = Property.create!(rdfs_class: @event_class, label: "Title", uri: "urn:title")
    source = @website.sources.create!(property: property, selected: true, language: "en", algorithm_value: "xpath=//h1")
    manual = en.statements.create!(source: source, cache: "Reviewed title", manual: true, selected_individual: true, status: "ok")
    before = manual.reload.attributes
    capture_ordered
    run = refresh
    assert_equal "imported", run.status, run.details.inspect
    assert_equal en.rdf_uri, @website.webpages.find_by!(url: event_url("fr", "bonjour")).rdf_uri
    assert_equal [event_url("en", "hello"), event_url("en", "hi")], run.details.dig("snapshot", "pages").find { |page| page["language"] == "en" }.dig("results", "Webpage URL List", "values")
    assert_equal before, manual.reload.attributes
    assert_equal 2, @website.webpages.event_pages.distinct.count(:rdf_uri)
    assert @website.resource_list_refresh_plan.keys.none? { |key| key.match?(/\A\d+\z/) }
    capture_ordered
    assert_no_difference("Webpage.count") { assert_equal "imported", refresh.status }
  end

  test "reviewed future Dates prevent past suppression and remain authoritative" do
    use_ordered_html
    unique_ordered_dates
    @website.update!(exclude_past_events: true)
    event = @website.webpages.create!(url: event_url("fr", "bonjour"), language: "fr", rdf_uri: "footlight:reviewed-date-owner", rdfs_class: @event_class,
      archive_date: Time.current.next_year)
    property = Property.create!(rdfs_class: @event_class, label: "Dates", uri: "urn:event:dates")
    source = @website.sources.create!(property: property, selected: false, algorithm_value: "manual=unused")
    statement = event.statements.create!(source: source, cache: JSON.generate(@date_values.fetch(event.url)), manual: true,
      selected_individual: true, status: "ok")
    before = statement.reload.attributes
    @probe = Object.new
    values = @date_values
    @probe.define_singleton_method(:call) do |website:, candidate:|
      old = candidate.discovered_url.end_with?("bonjour")
      ResourceLists::EventDatesProbe::Result.new(status: old ? "undated" : "dated",
        dates: old ? [] : values.fetch(candidate.discovered_url), evidence: old ? { past_event: { kind: "site_past_event_marker" } } : {})
    end
    capture_ordered
    run = refresh
    assert_equal "imported_with_issues", run.status, run.error_message
    assert_match(/Reviewed Dates/, run.details.fetch("held_candidates").fetch(event.url))
    assert_empty @website.resource_list_exclusions
    assert event.reload.archive_date.future?
    assert_equal before, statement.reload.attributes
    assert_equal "footlight:reviewed-date-owner", event.rdf_uri
    assert @website.webpages.find_by!(url: event_url("en", "hello")).resource_list_identity_pending?
    assert_equal 4, @website.webpages.event_pages.count
  end

  test "normal JSON URL DSL is executed without fetching an unused root or requiring XML" do
    use_ordered_html
    use_ordered_explicit_keys
    unique_ordered_dates
    @website.sources.joins(:property).where(properties: { label: "Webpage URL List" }).each do |source|
      language = source.language
      source.update!(algorithm_value: "json_url=\"https://example.org/#{language}/api\";json=$json['events'];ruby=$array.flatten")
      keys = language == "fr" ? %w[bonjour salut] : %w[hello hi]
      url = "https://example.org/#{language}/api"
      Distillator::FetchService.expects(:fetch_result).once.with { |**args| args[:url] == url }.returns(response(url, JSON.generate(events: keys.map { |key| event_url(language, key) })))
    end
    assert_equal "imported", refresh.status
    assert_equal 2, @website.webpages.event_pages.distinct.count(:rdf_uri)
  end

  test "missing ordered counterpart holds natural proposals without inventing an offset pair" do
    use_ordered_html
    unique_ordered_dates
    capture_ordered(fr: %w[bonjour], en: %w[hello hi])
    run = refresh
    assert_equal "imported_with_issues", run.status
    assert_acquired_without_association
    assert_equal 3, run.details.fetch("held_candidates").size
    assert run.details.fetch("held_candidates").values.any? { |issue| issue.include?("ordering_disruption") }
  end

  test "natural position and identical Dates never establish correspondence without a key" do
    use_ordered_html
    unique_ordered_dates
    @date_values.transform_values! { ["2027-03-01T20:00:00-05:00"] }
    capture_ordered
    run = refresh
    assert_equal "imported_with_issues", run.status
    assert_acquired_without_association
    assert run.details.fetch("held_candidates").values.all? { |issue| issue.include?("Natural list position") }
  end

  test "reviewed correspondence corrects ordering and survives an unchanged fresh collection" do
    use_ordered_html
    unique_ordered_dates
    capture_ordered(en: %w[hi hello])
    first = refresh
    assert_equal "imported_with_issues", first.status
    assert_acquired_without_association
    audit = ResourceLists::StoredPairingAudit.call(website: @website)
    digest = ResourceLists::PairingReview.inventory_digest(audit)
    [["hello", "bonjour"], ["hi", "salut"]].each do |en, fr|
      ResourceLists::PairingReview.call(website: @website, en_url: event_url("en", en), fr_url: event_url("fr", fr), action: "pair", reviewer: "QA", expected_digest: digest)
    end
    capture_ordered(en: %w[hi hello])
    assert_equal "imported", refresh.status
    assert_equal @website.webpages.find_by!(url: event_url("en", "hello")).rdf_uri, @website.webpages.find_by!(url: event_url("fr", "bonjour")).rdf_uri
    capture_ordered(en: %w[hi hello])
    assert_no_difference("Webpage.count") { assert_equal "imported", refresh.status }
    statuses = ResourceLists::PairingReviewStatus.call(website: @website, audit: ResourceLists::StoredPairingAudit.call(website: @website), decisions: PairingReviewDecision.latest_for(@website))
    assert statuses.values.all? { |value| value.status == "current_review" }
  end

  test "contradictory established natural owners are held and their Statements remain authoritative" do
    use_ordered_html
    unique_ordered_dates
    en = @website.webpages.create!(url: event_url("en", "hello"), language: "en", rdf_uri: "footlight:sitemap-calendar_old-en", rdfs_class: @event_class)
    fr = @website.webpages.create!(url: event_url("fr", "bonjour"), language: "fr", rdf_uri: "footlight:sitemap-calendar_old-fr", rdfs_class: @event_class)
    capture_ordered
    run = refresh
    assert_equal "imported_with_issues", run.status
    assert run.details.fetch("held_candidates").keys.include?(en.url)
    assert_equal "footlight:sitemap-calendar_old-en", en.reload.rdf_uri
    assert_equal "footlight:sitemap-calendar_old-fr", fr.reload.rdf_uri
    assert_equal 1, @website.webpages.where(url: en.url).count
  end

  test "normal DSL XML collection has no required per-list configuration" do
    @website.update!(resource_list_refresh_plan: {})
    capture
    probe(good_dates)
    run = refresh
    assert_equal "imported", run.status
    assert_equal "keyed", run.details["pairing_mode"]
    assert_equal 4, @website.webpages.event_pages.count
    assert run.details.dig("snapshot", "proofs").all? { |proof| proof["kind"] == "dsl" }
  end

  test "explicit operator keys replace natural order without reordering DSL output" do
    use_ordered_html
    unique_ordered_dates
    @website.update!(resource_list_pairing_mode: "keyed")
    keys = { "bonjour" => "one", "hello" => "one", "salut" => "two", "hi" => "two" }
    @website.sources.joins(:property).where(properties: { label: "URI List" }).update_all(
      algorithm_value: "%%RL-URL%%;ruby=$array.map { |url| \"footlight:sitemap-calendar_\" + #{keys.inspect}.fetch(url.split('/').last) }")
    capture_ordered(en: %w[hi hello])
    run = refresh
    assert_equal "imported", run.status
    assert_equal "footlight:sitemap-calendar_one", @website.webpages.find_by!(url: event_url("en", "hello")).rdf_uri
    assert_equal "footlight:sitemap-calendar_one", @website.webpages.find_by!(url: event_url("fr", "bonjour")).rdf_uri
    assert_equal [event_url("en", "hi"), event_url("en", "hello")], run.details.dig("snapshot", "pages").find { |page| page["language"] == "en" }.dig("results", "Webpage URL List", "values")
  end

  test "unplanned keyed workflow reverses one to two to one languages without changing old owners" do
    use_ordered_html
    use_ordered_explicit_keys
    unique_ordered_dates
    @website.update!(default_language: "en", resource_list_language_mode: "single")
    capture_ordered
    assert_equal "imported", refresh.status
    old = @website.webpages.event_pages.order(:id).pluck(:id, :url, :rdf_uri, :archive_date)
    assert_equal 2, old.size
    @website.update!(default_language: "fr", resource_list_language_mode: "bilingual")
    capture_ordered
    assert_equal "imported", refresh.status
    assert_equal 4, @website.webpages.event_pages.count
    @website.update!(resource_list_language_mode: "single")
    capture_ordered
    assert_equal "imported", refresh.status
    assert_equal old, @website.webpages.where(id: old.map(&:first)).order(:id).pluck(:id, :url, :rdf_uri, :archive_date)
    @website.update!(default_language: "en", resource_list_language_mode: "bilingual")
    capture_ordered
    assert_no_difference("Webpage.count") { assert_equal "imported", refresh.status }
    assert_equal 2, @website.webpages.event_pages.distinct.count(:rdf_uri)
  end

  test "ambiguous supplied keys remain fully collected and held in the existing reconciliation" do
    use_ordered_html
    unique_ordered_dates
    @website.update!(resource_list_pairing_mode: "keyed")
    @website.sources.joins(:property).where(properties: { label: "URI List" }).update_all(algorithm_value: '%%RL-URL%%;ruby=$array.map { "footlight:sitemap-calendar_collision" }')
    capture_ordered
    run = refresh
    assert_equal "complete_capture", run.details.dig("snapshot", "status")
    assert_equal "imported_with_issues", run.status
    assert_equal 4, run.details.fetch("held_candidates").size
    assert_acquired_without_association
    assert_equal "ambiguous", run.details.dig("reconciliation", "rows").first.fetch("status")
  end

  test "automatic correspondence never falls back to position for disjoint supplied keys" do
    use_ordered_html
    unique_ordered_dates
    @website.update!(resource_list_refresh_plan: {})
    @website.sources.joins(:property).where(properties: { label: "URI List" }).update_all(
      algorithm_value: '%%RL-URL%%;ruby=$array.map { |url| "footlight:sitemap-calendar_custom_#{url.split("/").last}" }')
    capture_ordered
    run = refresh
    assert_equal "imported_with_issues", run.status, run.error_message
    assert_equal "keyed", run.details.fetch("pairing_mode")
    assert_equal 4, run.details.fetch("held_candidates").size
    assert_acquired_without_association
  end

  test "a changed ordered inventory requires revalidation rather than silently restoring automatic pairing" do
    use_ordered_html
    unique_ordered_dates
    capture_ordered(en: %w[hi hello])
    refresh
    digest = ResourceLists::PairingReview.inventory_digest(ResourceLists::StoredPairingAudit.call(website: @website))
    ResourceLists::PairingReview.call(website: @website, en_url: event_url("en", "hello"), fr_url: event_url("fr", "bonjour"), action: "pair", reviewer: "QA", expected_digest: digest)
    capture_ordered
    run = refresh
    assert_equal "imported_with_issues", run.status
    assert run.details.fetch("held_candidates").fetch(event_url("en", "hello")).include?("changed since review")
    assert_acquired_without_association(@website.webpages.where(url: [event_url("en", "hello"), event_url("fr", "bonjour")]))
  end

  test "default unplanned correspondence displays natural order but holds uncertain identities" do
    use_ordered_html
    unique_ordered_dates
    @website.update!(resource_list_refresh_plan: {})
    assert_equal "auto", @website.resource_list_pairing_mode
    capture_ordered
    run = refresh
    assert_equal "imported_with_issues", run.status
    assert_equal "natural", run.details["pairing_mode"]
    assert_acquired_without_association
  end

  test "single language Date holds remain visible and retryable in the same reconciliation table" do
    use_ordered_html
    unique_ordered_dates
    @website.update!(resource_list_language_mode: "single", default_language: "fr", exclude_past_events: true)
    @date_values[event_url("fr", "bonjour")] = []
    capture_ordered
    run = refresh
    assert_equal "imported_with_issues", run.status
    audit = ResourceLists::StoredPairingAudit.call(website: @website)
    table = ResourceLists::PairingAuditTable.call(comparison: ResourceLists::PairingComparison.for_audit(website: @website, audit: audit), filter: "needs_review")
    assert_equal 1, table.filtered_count
    assert_equal event_url("fr", "bonjour"), table.rows.first[:fr].first[:url]
    assert_acquired_without_association(@website.webpages.where(url: event_url("fr", "bonjour")))
    assert_empty @website.resource_list_exclusions
  end

  test "a confirmed Place ResourceList retains its own workflow on a bilingual Event website" do
    use_ordered_html
    use_ordered_explicit_keys
    unique_ordered_dates
    RdfsClass.find_or_create_by!(name: "Place")
    other = @website.webpages.create!(url: "https://example.org/places", language: "fr", rdf_uri: "urn:place-list", rdfs_class: @list_class)
    source = @website.sources.create!(property: @properties.fetch("RDF Class"), selected: true, language: "fr", algorithm_value: "manual=Place")
    statement = other.statements.create!(source: source, selected_individual: true, cache: "Place", status: "ok")
    before = statement.reload.attributes
    capture_ordered
    assert_equal "imported", refresh.status
    assert_equal before, statement.reload.attributes
    refute ResourceLists::DiscoveryClass.coordinated_event_list?(other)
  end

  test "normal API DSL remains authoritative without fetching an unused ResourceList root" do
    use_ordered_html
    use_ordered_explicit_keys
    unique_ordered_dates
    @website.sources.joins(:property).where(properties: { label: "Webpage URL List" }).each do |source|
      language = source.language
      source.update!(algorithm_value: "api=\"https://example.org/#{language}/api\";ruby=$array['events']")
      keys = language == "fr" ? %w[bonjour salut] : %w[hello hi]
      endpoint = "https://example.org/#{language}/api"
      result = stub("API response", code: 200, body: JSON.generate(events: keys.map { |key| event_url(language, key) }), headers: {})
      HTTParty.expects(:get).with(endpoint).once.returns(result)
    end
    Distillator::FetchService.expects(:fetch_result).never
    assert_equal "imported", refresh.status
    assert_equal 2, @website.webpages.event_pages.distinct.count(:rdf_uri)
  end

  test "a normal HTML challenge cannot erase last good URL lists by extracting an empty array" do
    use_ordered_html
    unique_ordered_dates
    before = Statement.order(:id).pluck(:id, :cache, :manual, :selected_individual)
    body = '<html><head><title>Pardon Our Interruption</title><meta name="robots" content="noindex"></head><body>We thought you were a bot. Please enable cookies and JavaScript.</body></html>'
    Distillator::FetchService.expects(:fetch_result).twice.returns(response(@fr.url, body))
    assert_raises(ResourceLists::CoordinatedRefresh::Invalid) { refresh }
    assert_equal before, Statement.order(:id).pluck(:id, :cache, :manual, :selected_individual)
    assert_empty @website.webpages.event_pages
  end

end
