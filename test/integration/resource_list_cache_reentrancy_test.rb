require "test_helper"

class ResourceListCacheReentrancyTest < ActionDispatch::IntegrationTest
  self.fixture_table_names = []
  URL = "https://www.placedesarts.com/sitemaps-1-section-event-1-sitemap-p1.xml"
  XML = '<?xml version="1.0"?><urlset><url><loc>https://www.placedesarts.com/evenement/concert</loc></url></urlset>'
  Response = Struct.new(:code, :body, :uri, :response)

  setup do
    Resolv.stubs(:getaddresses).with("www.placedesarts.com").returns(["93.184.216.34"])
  end

  def native_result
    { status: :ok, body: XML, raw_body: XML, http_code: 200, headers: { content_type: "application/xml" },
      final_url: URL, redirect_chain: [], fetch_path: "native", wringer: { signals: {}, hints: [] } }
  end

  test "actual compatibility endpoint can insert the same cache before outer Shadow persistence" do
    local = "http://localhost:3000/websites/wring"
    context = self
    calls = 0
    agent = Object.new
    agent.define_singleton_method(:history) { [] }
    agent.define_singleton_method(:get) do |target|
      calls += 1
      context.assert_equal local, target
      # The framework dispatches the real compatibility controller and its
      # internal FetchCacheStore; no publisher or local HTTP server is used.
      context.get context.wring_websites_path, params: { uri: URL, format: "raw" }
      context.assert_response :success
      Response.new(200, context.response.body, URI(local), { "Content-Type" => "text/html" })
    end
    Distillator::NativeFetch.expects(:fetch).twice.returns(native_result)
    result = Distillator::FetchCacheStore.fetch(uri: URL, mode: :shadow, agent: agent,
      use_wringer: ->(*) { local }, safe_wringer_call: ->(&block) { block.call.body })
    assert_equal XML, result.body
    assert_equal 1, Distillator::FetchCache.where(uri_key: result.uri_key).count
    assert_equal 200, result.http_response_code
    assert_equal 1, calls
  end

  test "Shadow native comparison excludes prior localhost history but retains native request evidence" do
    agent = Mechanize.new
    local = "http://localhost:3000/websites/wring"
    legacy = Response.new(200, JSON.generate(html: XML, final_url: URL, http_code: 200), URI(local), {})
    native = Response.new(200, XML, URI(URL), { "Content-Type" => "application/xml" })
    agent.history.push(legacy)
    agent.define_singleton_method(:get) do |target|
      value = target == local ? legacy : native
      history.push(value)
      value
    end
    captured = nil
    Distillator::FetchShadowComparator.expects(:compare).with do |**args|
      captured = args[:internal]
      true
    end
    result = Distillator::FetchService.fetch_result(url: URL, mode: :shadow, agent: agent, render_js: false,
      scrape_options: {}, use_wringer: ->(*) { local }, safe_wringer_call: ->(&block) { JSON.parse(block.call.body) })
    assert_equal :ok, result[:status]
    assert_equal :ok, captured[:status]
    assert_equal [URL], captured[:redirect_chain]
    assert_equal [local], agent.history.map { |page| page.uri.to_s }.uniq
  end

  test "comparison history isolation restores history on failure and still rejects an actual private redirect hop" do
    agent = Mechanize.new
    prior = Response.new(200, "old", URI("http://localhost:3000/websites/wring"), {})
    agent.history.push(prior)
    assert_raises(RuntimeError) { Distillator::FetchService.send(:with_comparison_history, agent) { raise "comparison interrupted" } }
    assert_equal [prior], agent.history.to_a
    agent.define_singleton_method(:get) do |_target|
      history.push(Response.new(302, "", URI("http://127.0.0.1/private-hop"), {}))
      value = Response.new(200, XML, URI(URL), { "Content-Type" => "application/xml" })
      history.push(value)
      value
    end
    result = Distillator::FetchService.send(:with_comparison_history, agent) do
      Distillator::FetchService.send(:guarded_internal_fetch, url: URL, render_js: false, scrape_options: {}, agent: agent)
    end
    assert_equal :abort, result[:status]
    assert_equal "DistillatorFetchBlocked", result.dig(:wringer, :error_type)
    assert_equal [prior], agent.history.to_a
  end

  test "two controlled XML documents complete discovery through the normal native cache and existing DSL" do
    # Fresh-fetch receipt checks use wall-clock timestamps. The controlled
    # native responses are instantaneous; keep acquisition and validation aligned.
    freeze_time
    site = Website.create!(name: "Controlled XML capture", seedurl: "xml-cache-fixture", default_language: "fr")
    list_class = RdfsClass.create!(name: "ResourceList")
    RdfsClass.create!(name: "Event")
    definitions = { "Webpage URL List" => "xpath=//loc",
      "URI List" => '%%RL-URL%%;ruby=$array.map { |url| "footlight:xml-cache-fixture_#{url.split("/").last}" }',
      "RDF Class" => "manual=Event" }
    properties = definitions.keys.to_h { |label| [label, Property.create!(label: label, rdfs_class: list_class, uri: "urn:xml:#{label.parameterize}")] }
    pages = 2.times.map do |index|
      page = site.webpages.create!(url: URL.sub("p1.xml", "p#{index+1}.xml"), language: "fr", rdf_uri: "urn:xml:list:#{index}", rdfs_class: list_class)
      definitions.each do |label, dsl|
        source = site.sources.create!(property: properties.fetch(label), language: "fr", selected: true, algorithm_value: dsl)
        page.statements.create!(source: source, selected_individual: true, status: "ok", cache: label == "RDF Class" ? "Event" : "[]")
      end
      page
    end
    results = pages.each_with_index.map do |page,index|
      body = XML.sub("/concert", "/concert-#{index+1}")
      native_result.merge(body: body, raw_body: body, final_url: page.url)
    end
    Distillator::NativeFetch.expects(:fetch).twice.returns(*results)
    plan = ResourceLists::DynamicDiscoveryPlan.parse(website: site, raw: pages.to_h { |page| [page.id.to_s, { "mode" => "single" }] })
    before = Statement.order(:id).pluck(:id, :cache, :manual, :selected_individual)
    capture = ResourceLists::DynamicDiscovery.call(website: site, plan: plan, fetch_mode: :internal)
    assert_equal "complete_capture", capture.status, capture.errors.inspect
    assert_equal 2, capture.candidates.size
    assert_equal 2, capture.to_h.fetch("pages").size
    assert_equal %w[concert-1 concert-2], capture.candidates.map { |candidate| candidate.discovered_url.split("/").last }.sort
    assert_equal 2, Distillator::FetchCache.where(normalized_url: pages.map(&:url)).count
    assert_equal before, Statement.order(:id).pluck(:id, :cache, :manual, :selected_individual)
    assert_empty site.webpages.event_pages
    assert_equal false, capture.to_h.fetch("import_authorized")
  end
end
