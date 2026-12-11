require "test_helper"

class ResourceLists::DynamicDiscoveryTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @website = Website.create!(name: "Dynamic calendar", seedurl: "dynamic-calendar", default_language: "en",
      graph_name: "https://example.org/graph", distillator_mode: "shadow")
    @list_class = RdfsClass.create!(name: "ResourceList")
    RdfsClass.create!(name: "Event")
    @properties = ResourceLists::GroupTest::REQUIRED_LABELS.to_h do |label|
      [label, Property.create!(rdfs_class: @list_class, label: label, uri: "urn:dynamic:#{label.parameterize}")]
    end
    @page, @sources = add_list(@website, "en")
    @config = config_for(@page)
  end

  def add_list(owner, language, target: nil)
    page = owner.webpages.create!(url: "https://example.org/#{language}/events?page=1&audience=1&audience=6",
      rdf_uri: "urn:dynamic:list:#{owner.id}:#{language}", language: language, rdfs_class: @list_class,
      discovery_target_website: target)
    algorithms = { "Webpage URL List" => "xpath=//article/a/@href",
      "URI List" => 'xpath=//article/@data-key;ruby=$array.map { |key| "footlight:dynamic-calendar_#{key}" }',
      "RDF Class" => "manual=Event" }
    sources = @properties.to_h do |label, property|
      source = owner.sources.create!(property: property, selected: true, language: language,
        algorithm_value: algorithms.fetch(label))
      page.statements.create!(source: source, selected_individual: true,
        status: "ok", cache: label == "RDF Class" ? "Event" : "last good list")
      [label, source]
    end
    [page, sources]
  end

  def config_for(page, max_pages: 3)
    { page.id.to_s => { "page_parameter" => "page", "next_xpath" => "//a[@rel='next']/@href",
      "terminal_xpath" => "//button[@aria-label='Next'][@disabled]", "max_pages" => max_pages } }
  end

  def html(language, keys, next_page: nil, terminal: false)
    cards = keys.map { |key| "<article data-key='#{key}'><a href='https://example.org/#{language}/shows/#{key}?performance=2'>Show</a></article>" }.join
    next_link = next_page ? "<a rel='next' href='?page=#{next_page}&amp;audience=1&amp;audience=6'>Next</a>" : ""
    "<html><body>#{cards}#{next_link}#{'<button aria-label="Next" disabled>Done</button>' if terminal}</body></html>"
  end

  def response(url, body)
    { status: :ok, body: body, raw_body: body, final_url: url, http_code: 200,
      headers: { content_type: "text/html" }, redirect_chain: [], fetch_path: "native",
      wringer: { signals: { network_status: "ok", content_type: "html" }, hints: [] }, duration_ms: 1 }
  end

  def expect_pages(pages = nil, render_js: false, **entries)
    pages ||= entries
    pages.each do |url, body|
      Distillator::FetchService.expects(:fetch_result).once.with do |**args|
        args[:url] == url && args[:render_js] == render_js
      end.returns(response(url, body))
    end
  end

  def collect(config = @config)
    plan = ResourceLists::DynamicDiscoveryPlan.parse(website: @website, raw: config)
    ResourceLists::DynamicDiscovery.call(website: @website, plan: plan)
  end

  test "complete monolingual traversal uses one body per page and keeps raw sightings without writes" do
    second = @page.url.sub("page=1", "page=2")
    third = @page.url.sub("page=1", "page=3")
    expect_pages(@page.url => html("en", %w[a b], next_page: 2),
      second => html("en", %w[b c], next_page: 3), third => html("en", [], terminal: true))
    before = Statement.order(:id).pluck(:id, :cache, :cache_refreshed)
    snapshot = nil
    assert_no_difference ["Webpage.count", "Statement.count", "Distillator::TransitionRun.count"] do
      snapshot = collect
    end
    # On intermittent full-suite failures, preserve the actual first-page
    # provenance rather than only the generic freshness rejection message.
    first_page_evidence = snapshot.to_h.fetch("pages").first&.slice("url", "status", "fetch", "errors")
    assert_equal "complete_capture", snapshot.status,
      { errors: snapshot.errors, first_page: first_page_evidence }.inspect
    assert_equal 3, snapshot.candidates.size
    assert_equal 2, snapshot.candidates.find { |row| row.proposed_rdf_uri.end_with?("_b") }.observations.size
    assert snapshot.candidates.all? { |row| row.identity_url.nil? && row.fetch_url == row.discovered_url }
    assert_includes snapshot.candidates.first.fetch_url, "?performance=2"
    assert_equal 3, snapshot.to_h.fetch("pages").size
    manifest = snapshot.to_h.fetch("prepared_source_manifest")
    assert_equal 3, manifest.fetch("entries").size
    assert_equal "prepared_source_inputs", manifest.fetch("basis")
    assert_equal manifest.fetch("digest"), ResourceLists::DiscoverySnapshot.digest_for(manifest)
    assert_equal snapshot.digest, ResourceLists::DiscoverySnapshot.from_h(snapshot.to_h).digest
    assert_equal false, snapshot.to_h.fetch("import_authorized")
    assert_equal before, Statement.order(:id).pluck(:id, :cache, :cache_refreshed)
    assert snapshot.frozen?
    assert_raises(FrozenError) { snapshot.candidates.first.observations << {} }
    copy = snapshot.to_h
    copy["candidates"].clear
    assert_equal 3, snapshot.candidates.size
  end

  test "single sitemap mode runs the existing XML Sources on one fresh response" do
    @sources.fetch("Webpage URL List").update!(algorithm_value: "xpath=//loc")
    @sources.fetch("URI List").update!(algorithm_value: 'xpath=//loc;ruby=$array.map { |url| "footlight:dynamic-calendar_#{url.split("/").last}" }')
    body = '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9"><url><loc>https://example.org/en/show</loc></url></urlset>'
    expect_pages(@page.url => body)
    snapshot = collect(@page.id.to_s => { "mode" => "single" })
    assert_equal "complete_capture", snapshot.status, snapshot.errors.inspect
    assert_equal ["https://example.org/en/show"], snapshot.candidates.map(&:discovered_url)
  end

  test "sitemap index follows only observed shards and combines overlap provenance" do
    @sources.fetch("Webpage URL List").update!(algorithm_value: "xpath=//loc")
    @sources.fetch("URI List").update!(algorithm_value: 'xpath=//loc;ruby=$array.map { |url| "footlight:dynamic-calendar_#{url.split("/").last}" }')
    index = '<sitemapindex xmlns="http://www.sitemaps.org/schemas/sitemap/0.9"><sitemap><loc>https://example.org/p1.xml</loc></sitemap><sitemap><loc>https://example.org/p7.xml</loc></sitemap></sitemapindex>'
    body = '<urlset><url><loc>https://example.org/en/show</loc></url></urlset>'
    expect_pages(@page.url => index, "https://example.org/p1.xml" => body, "https://example.org/p7.xml" => body)
    snapshot = collect(@page.id.to_s => { "mode" => "sitemap_index", "max_pages" => 2 })
    assert_equal "complete_capture", snapshot.status, snapshot.errors.inspect
    assert_equal 1, snapshot.candidates.size
    assert_equal 2, snapshot.candidates.first.observations.size
  end

  test "index shard budget and foreign origin fail before any shard is fetched" do
    ["https://foreign.example/p1.xml", "https://example.org/p1.xml</loc></sitemap><sitemap><loc>https://example.org/p2.xml"].each do |loc|
      expect_pages(@page.url => "<sitemapindex><sitemap><loc>#{loc}</loc></sitemap></sitemapindex>")
      snapshot = collect(@page.id.to_s => { "mode" => "sitemap_index", "max_pages" => 1 })
      assert_equal "incomplete", snapshot.status
      assert_empty snapshot.candidates
    end
  end

  test "different EN and FR pagination lengths produce one complete snapshot and keyed preview" do
    french, = add_list(@website, "fr")
    config = @config.merge(config_for(french, max_pages: 1))
    expect_pages(@page.url => html("en", %w[b], next_page: 2),
      @page.url.sub("page=1", "page=2") => html("en", %w[a], terminal: true),
      french.url => html("fr", %w[a b], terminal: true))
    tested = ResourceLists::GroupTest.call(website: @website, dynamic_lists: config)
    assert_equal "passed", tested.status, tested.details.inspect
    assert_equal "complete_capture", tested.details.dig(:verdicts, :discovery)
    assert_equal "candidate_alignment", tested.details.dig(:verdicts, :pairing)
    run = ResourceListTestRun.create!(website: @website, status: tested.status,
      details: tested.details, completed_at: Time.current)
    preview = ResourceLists::DiagnosticPairingPreview.call(website: @website, run: run)
    assert_equal 2, preview.comparison.rows.size
    assert preview.comparison.rows.all? { |row| row[:status] == "candidate_pair" }
    assert_equal false, preview.comparison.import_authorized
  end


  test "linked ResourceList shortcut mints destination Website identities" do
    @page.destroy!
    owner = Website.create!(name: "List owner for URI shortcut", seedurl: "list-owner",
      default_language: "fr", graph_name: "https://example.org/owner-shortcut", distillator_mode: "shadow")
    linked, sources = add_list(owner, "fr", target: @website)
    sources.fetch("Webpage URL List").update!(algorithm_value: "url_xpath=//article/a/@href")
    sources.fetch("URI List").update!(algorithm_value: '%%RL-URL%%;uri="footlight"')
    expect_pages(linked.url => html("fr", ["a"], terminal: true))
    snapshot = collect(config_for(linked, max_pages: 1))
    assert_equal "complete_capture", snapshot.status, snapshot.errors.inspect
    assert_equal ["http://kg.footlight.io/resource/dynamic-calendar_a"],
      snapshot.candidates.map(&:proposed_rdf_uri).map { |uri| uri.sub(/\Afootlight:/, "http://kg.footlight.io/resource/") }
  end

  test "linked ResourceList owner uses its own Sources and destination identity namespace" do
    @page.destroy!
    owner = Website.create!(name: "Separate list owner", seedurl: "dynamic-list-owner", default_language: "fr",
      graph_name: "https://example.org/owner", distillator_mode: "shadow")
    linked, = add_list(owner, "fr", target: @website)
    expect_pages(linked.url => html("fr", ["a"], terminal: true))
    snapshot = collect(config_for(linked, max_pages: 1))
    assert_equal "complete_capture", snapshot.status, snapshot.errors.inspect
    assert_equal owner.id, snapshot.candidates.first.observations.first.fetch(:owner_website_id)
    assert_equal [owner.id], snapshot.to_h.dig("prepared_source_manifest", "entries").pluck("owner_website_id").uniq
    assert_equal @website.id, snapshot.to_h.fetch("website_id")
  end

  test "prepared Source fingerprints survive library edits and failed collection without per-edit checkpoints" do
    library = DslLibraryEntry.create!(name: "DISCOVERY_PROOF_URLS", body: "xpath=//article/a/@href")
    source = @sources.fetch("Webpage URL List")
    source.update!(algorithm_value: "$$DISCOVERY_PROOF_URLS$$")
    expect_pages(@page.url => html("en", ["a"], terminal: true))
    first = collect
    assert_equal "complete_capture", first.status, first.errors.inspect
    original = first.to_h.fetch("prepared_source_manifest")
    a = original.fetch("entries").find { |entry| entry["source_id"] == source.id }
    assert_equal Digest::SHA256.hexdigest(source.algorithm_value), a["algorithm_digest"]
    assert_equal Digest::SHA256.hexdigest(JSON.generate(["xpath=//article/a/@href"])), a["prepared_steps_digest"]
    assert_equal "prepared_steps", a["basis"]
    refute_includes original.to_json, "xpath="

    library.update!(body: "xpath=//nonexistent/@href")
    expect_pages(@page.url => html("en", ["a"], terminal: true))
    assert_no_difference("HealthSourceCheckpoint.count") do
      second = collect
      assert_equal "incomplete", second.status
      changed = second.to_h.fetch("prepared_source_manifest")
      b = changed.fetch("entries").find { |entry| entry["source_id"] == source.id }
      assert_equal a["algorithm_digest"], b["algorithm_digest"]
      refute_equal a["prepared_steps_digest"], b["prepared_steps_digest"]
      refute_equal original["digest"], changed["digest"]
      assert_equal original, first.to_h.fetch("prepared_source_manifest")
    end
  end

  test "page rendering requirement is shared by URL and URI DSL" do
    @sources.fetch("RDF Class").update!(render_js: true)
    expect_pages({ @page.url => html("en", ["a"], terminal: true) }, render_js: true)
    snapshot = collect
    assert_equal "complete_capture", snapshot.status, snapshot.errors.inspect
  end

  test "page limit and absence of terminal evidence cannot certify completion" do
    expect_pages(@page.url => html("en", ["a"], next_page: 2))
    snapshot = collect(config_for(@page, max_pages: 1))
    assert_equal "incomplete", snapshot.status
    assert snapshot.errors.any? { |error| error.include?("truncated_pagination") }
  end

  test "redirects outside the configured page grammar remain fetch failures with their actual reason" do
    Distillator::FetchService.expects(:fetch_result).once.returns(
      response("https://example.org/unrelated", html("en", ["a"], terminal: true)))
    snapshot = collect
    assert_equal "incomplete", snapshot.status
    assert snapshot.errors.any? { |error| error.include?("Fresh successful capture not confirmed") }, snapshot.errors.inspect
    refute snapshot.errors.any? { |error| error.include?("timestamp unavailable") }
    assert_empty snapshot.candidates
  end

  test "next link must preserve all filters and advance exactly one page" do
    body = html("en", ["a"], next_page: 2).sub("&amp;audience=6", "")
    expect_pages(@page.url => body)
    snapshot = collect
    assert_equal "incomplete", snapshot.status
    assert snapshot.errors.any? { |error| error.include?("changes filters") }
  end

  test "empty extraction with explicit terminal is observable but is not event discovery" do
    expect_pages(@page.url => html("en", [], terminal: true))
    snapshot = collect
    assert_equal "no_event_discovery", snapshot.status
    assert_empty snapshot.candidates
  end

  test "empty nonterminal extraction cannot certify discovery" do
    expect_pages(@page.url => html("en", [], next_page: 2))
    assert collect.errors.any? { |error| error.include?("Empty nonterminal extraction") }
  end

  test "failure retains actual fetch and partial Source evidence without promoting candidates" do
    @sources.fetch("URI List").update!(algorithm_value: 'ruby=["footlight:wrong-namespace_a"]')
    expect_pages(@page.url => html("en", ["a"], terminal: true))
    tested = ResourceLists::GroupTest.call(website: @website, dynamic_lists: @config)
    assert_equal "failed", tested.status
    assert_equal "failed", tested.details.dig(:verdicts, :extraction)
    page = tested.details.fetch(:pages).first
    assert_equal "failed", page.fetch("status")
    assert_equal "passed", page.dig("results", "Webpage URL List", "status")
    assert_equal "failed", page.dig("results", "URI List", "status")
    assert_equal "not_evaluated", page.dig("results", "RDF Class", "status")
    assert_equal 200, page.dig("fetch", "http_status")
    assert_equal 1, tested.details.fetch(:sources_passed)
    assert_empty tested.details.dig(:snapshot, "candidates")
  end

  test "a complete empty counterpart calendar is not classified as failed extraction" do
    french, = add_list(@website, "fr")
    expect_pages(@page.url => html("en", ["a"], terminal: true), french.url => html("fr", [], terminal: true))
    tested = ResourceLists::GroupTest.call(website: @website,
      dynamic_lists: config_for(@page, max_pages: 1).merge(config_for(french, max_pages: 1)))
    assert_equal "passed", tested.status, tested.details.inspect
    assert_equal "passed", tested.details.dig(:verdicts, :extraction)
    assert_equal "complete_capture", tested.details.dig(:verdicts, :discovery)
    assert_equal "inconclusive", tested.details.dig(:verdicts, :pairing)
    assert_equal false, tested.details.fetch(:import_authorized)
  end

  test "oversized and malformed traversal plans never fall back to normal DSL" do
    Distillator::FetchService.expects(:fetch_result).never
    ["", " ", "not json", "x" * (ResourceLists::DynamicDiscoveryPlan::MAX_BYTES + 1)].each do |value|
      assert_raises(ResourceLists::DynamicDiscoveryPlan::Invalid) do
        ResourceLists::GroupTest.call(website: @website, dynamic_lists: value)
      end
    end
  end

  test "configuration edits during a capture invalidate its completed result" do
    Distillator::FetchService.stubs(:fetch_result).with do |**args|
      @sources.fetch("URI List").update!(algorithm_value: "manual=changed")
      args[:url] == @page.url
    end.returns(response(@page.url, html("en", ["a"], terminal: true)))
    snapshot = collect
    assert_equal "incomplete", snapshot.status
    assert_includes snapshot.errors, "configuration_changed_during_discovery"
  end

  test "explicit navigation inside Source DSL is rejected before fetching" do
    DslLibraryEntry.create!(name: "DYNAMIC_URLS", body: "url=https://example.org/other;xpath=//a/@href")
    @sources.fetch("Webpage URL List").update!(algorithm_value: "$$DYNAMIC_URLS$$")
    Distillator::FetchService.expects(:fetch_result).never
    snapshot = collect
    assert_equal "incomplete", snapshot.status
    assert snapshot.errors.any? { |error| error.include?("multi-document DSL") }
  end

  test "failed fresh fetch preserves last good cache and never certifies its preserved body" do
    expect_pages(@page.url => html("en", ["a"], terminal: true))
    assert_equal "complete_capture", collect.status
    cache = Distillator::FetchCache.find_by!(normalized_url: Distillator::WringerUrlKey.call(@page.url).normalized_url)
    good_body = cache.body
    Distillator::FetchService.expects(:fetch_result).once.returns({ status: :abort, body: "", http_code: 503,
      headers: {}, final_url: @page.url, wringer: { signals: { network_status: "error", content_success: false } } })
    snapshot = collect
    assert_equal "incomplete", snapshot.status
    assert_equal good_body, cache.reload.body
    assert_empty snapshot.candidates
  end

  test "configuration must cover relevant lists, start at the beginning and remain bounded" do
    Distillator::FetchService.expects(:fetch_result).never
    assert_raises(ResourceLists::DynamicDiscoveryPlan::Invalid) { collect({ "999999" => @config.values.first }) }
    @page.update!(url: @page.url.sub("page=1", "page=3"))
    assert_raises(ResourceLists::DynamicDiscoveryPlan::Invalid) { collect }
    @page.update!(url: @page.url.sub("page=3", "page=1"))
    assert_raises(ResourceLists::DynamicDiscoveryPlan::Invalid) { collect(config_for(@page, max_pages: 51)) }
    bad = @config.deep_dup
    bad[@page.id.to_s]["terminal_xpath"] = "count(//article)"
    assert_raises(ResourceLists::DynamicDiscoveryPlan::Invalid) { collect(bad) }
  end

  test "dynamic bilingual discovery feeds independent Dates verification before any Event creation" do
    french, = add_list(@website, "fr")
    @website.update!(pairing_verification_mode: "strict")
    event_class = RdfsClass.find_by!(name: "Event")
    dates = Property.create!(rdfs_class: event_class, label: "Dates", value_datatype: "xsd:dateTime", uri: "urn:dynamic:dates")
    %w[en fr].each do |language|
      @website.sources.create!(property: dates, selected: true, language: language,
        algorithm_value: "xpath=//time/@datetime")
    end
    expect_pages(@page.url => html("en", ["a"], terminal: true), french.url => html("fr", ["a"], terminal: true))
    tested = ResourceLists::GroupTest.call(website: @website,
      dynamic_lists: config_for(@page, max_pages: 1).merge(config_for(french, max_pages: 1)))
    assert_equal "passed", tested.status, tested.details.inspect
    discovery = ResourceListTestRun.create!(website: @website, status: tested.status,
      completed_at: Time.current, details: tested.details)
    # JSONB has reordered object keys on reload: this must not corrupt the digest.
    audit = ResourceLists::DiscoveryPairingAudit.call(website: @website, run: discovery.reload)
    assert audit
    %w[en fr].each do |language|
      url = "https://example.org/#{language}/shows/a?performance=2"
      expect_pages(url => '<html><body><time datetime="2027-03-14T20:00:00-04:00">Date</time></body></html>')
    end
    AddWebpagesJob.expects(:perform_later).never
    assert_no_difference ["Webpage.count", "Statement.count", "Distillator::TransitionRun.count"] do
      assert_difference("PairingVerificationRun.count", 1) do
        StrictPairingVerificationJob.perform_now(@website.id, discovery_run_id: discovery.id)
      end
    end
    verified = PairingVerificationRun.latest_for(@website)
    assert_equal "verified", verified.status, verified.details.inspect
    assert_equal discovery.id, verified.details.fetch("discovery_run_id")
    assert_equal %w[agree], verified.details.fetch("rows").map { |row| row.fetch("status") }
    assert ResourceLists::StrictPairingVerification.current?(run: verified, website: @website, audit: audit)
    # Duplicate job delivery must not spend another pair of event fetches.
    assert_no_difference("PairingVerificationRun.count") do
      StrictPairingVerificationJob.perform_now(@website.id, discovery_run_id: discovery.id)
    end
  end

  test "failed or altered diagnostic snapshots cannot feed verification" do
    french, = add_list(@website, "fr")
    expect_pages(@page.url => html("en", ["a"], terminal: true), french.url => html("fr", ["a"], terminal: true))
    tested = ResourceLists::GroupTest.call(website: @website,
      dynamic_lists: config_for(@page, max_pages: 1).merge(config_for(french, max_pages: 1)))
    discovery = ResourceListTestRun.create!(website: @website, status: tested.status,
      completed_at: Time.current, details: tested.details)
    assert ResourceLists::DiscoveryPairingAudit.call(website: @website, run: discovery.reload)
    data = discovery.details.deep_dup
    data["snapshot"]["candidates"].first["proposed_rdf_uri"] = "footlight:dynamic-calendar_wrong"
    discovery.update!(details: data)
    assert_nil ResourceLists::DiscoveryPairingAudit.call(website: @website, run: discovery.reload)
    discovery.update!(details: tested.details, status: "failed")
    assert_nil ResourceLists::DiscoveryPairingAudit.call(website: @website, run: discovery.reload)
  end

  test "URL XPath and URI shortcut consume each page's current extraction in dynamic discovery" do
    @sources.fetch("Webpage URL List").update!(algorithm_value: "url_xpath=//article/a/@href")
    @sources.fetch("URI List").update!(algorithm_value: '%%RL-URL%%;uri="footlight"')
    second = @page.url.sub("page=1", "page=2")
    expect_pages(@page.url => html("en", %w[z a], next_page: 2),
      second => html("en", %w[b], terminal: true))
    before = Statement.order(:id).pluck(:id, :cache, :cache_refreshed)
    snapshot = collect
    assert_equal "complete_capture", snapshot.status, snapshot.errors.inspect
    assert_equal %w[z a b], snapshot.candidates.map { |row| row.proposed_rdf_uri.split("_").last }
    assert_equal [
      "https://example.org/en/shows/z?performance=2",
      "https://example.org/en/shows/a?performance=2",
      "https://example.org/en/shows/b?performance=2"
    ], snapshot.candidates.map(&:discovered_url)
    assert_equal before, Statement.order(:id).pluck(:id, :cache, :cache_refreshed)
    assert_equal false, snapshot.to_h.fetch("import_authorized")
  end

  test "optional pairing key Source extracts generic strings without changing RDF identities" do
    property = Property.create!(rdfs_class: @list_class, label: "Pairing Key List", uri: nil)
    source = @website.sources.create!(property: property, selected: true, language: "en", label: "Publisher data ID",
      algorithm_value: "xpath=//article/@data-key")
    @page.statements.create!(source: source, selected_individual: true, status: "ok", cache: "[]")
    expect_pages(@page.url => html("en", %w[z a], terminal: true))
    snapshot = collect
    assert_equal "complete_capture", snapshot.status, snapshot.errors.inspect
    assert_equal %w[z a], snapshot.candidates.map { |candidate| candidate.context.fetch("pairing_key") }
    assert_equal %w[dynamic-calendar_z dynamic-calendar_a],
      snapshot.candidates.map { |candidate| candidate.proposed_rdf_uri.split("footlight:").last }
    assert_equal "Publisher data ID", source.label
  end

  test "optional pairing key Source must retain one value per discovered URL" do
    property = Property.create!(rdfs_class: @list_class, label: "Pairing Key List", uri: nil)
    source = @website.sources.create!(property: property, selected: true, language: "en",
      algorithm_value: "xpath=//article/@data-key;ruby=$array.take(1)")
    @page.statements.create!(source: source, selected_individual: true, status: "ok", cache: "[]")
    expect_pages(@page.url => html("en", %w[a b], terminal: true))
    snapshot = collect
    assert_equal "incomplete", snapshot.status
    assert snapshot.errors.any? { |error| error.include?("URL and Pairing Key List counts differ") }, snapshot.errors.inspect
  end

  test "URI shortcut refuses use as a Webpage URL Source" do
    @sources.fetch("Webpage URL List").update!(algorithm_value: '%%RL-URL%%;uri="footlight"')
    snapshot = collect
    assert_equal "incomplete", snapshot.status
    assert snapshot.errors.any? { |error| error.include?("%%RL-URL%% must begin the URI List or Pairing Key List DSL") }, snapshot.errors.inspect
  end

end
