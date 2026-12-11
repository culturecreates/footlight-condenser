require "test_helper"

class SourceTests::CachedRunTest < ActiveSupport::TestCase
  setup do
    @source = sources(:one)
    @webpage = webpages(:one)
    @webpage.update!(url: "https://example.org/cached-test")
    @html = '<h1>Title</h1><p>Price</p>'
    @document = Distillator::CachedDocumentResolver::Document.new(id: 42, body: @html, html: nil,
      successful_refresh: 1.hour.ago, scrape_date: 1.hour.ago, http_response_code: 200,
      final_url: @webpage.url, uri_key: "fixture", provenance: { namespace: "shared_read_only" })
    Distillator::CachedDocumentResolver.stubs(:call).with(website: @webpage.website, url: @webpage.url,
      wringer: nil, local_only: true).returns(@document)
  end

  test "cached Source executes existing runner with complete small values and library origins without persistence" do
    entry = DslLibraryEntry.create!(name: "CACHED_TEST_TITLE", body: "xpath=//h1")
    @source.update!(algorithm_value: '$$CACHED_TEST_TITLE$$;ruby=$array.map(&:upcase)')
    before_source = @source.reload.attributes
    before_statement = statements(:one).reload.attributes
    before_page = @webpage.reload.attributes
    assert_no_difference ["Statement.count", "Distillator::FetchCache.count", "Webpage.count", "Source.count"] do
      result = SourceTests::CachedRun.call(source: @source, webpage: @webpage)
      assert_equal "completed", result.fetch("outcome")
      assert_equal ["TITLE"], result.dig("result", "value")
      assert_equal ["Title"], result.dig("steps", 0, "output", "value")
      assert_equal entry.name, result.dig("steps", 0, "library", 0, "name")
      assert_equal entry.revision, result.dig("steps", 0, "library", 0, "revision")
      assert_equal @document.fingerprint, result.fetch("document_fingerprint")
      assert_equal 2, result.fetch("steps").size
      assert_equal [0, 1], result.fetch("steps").map { |step| step.fetch("source_slot") }
    end
    assert_equal before_source, @source.reload.attributes
    assert_equal before_statement, statements(:one).reload.attributes
    assert_equal before_page, @webpage.reload.attributes
  end

  test "nested Offer properties use Event webpages through the production property graph" do
    aggregate = RdfsClass.create!(name: "CachedTestAggregateOffer")
    Property.create!(rdfs_class: @webpage.rdfs_class, label: "Test aggregate", value_datatype: "bnode", expected_class: aggregate.name)
    Property.create!(rdfs_class: aggregate, label: "Test offer", value_datatype: "bnode", expected_class: "Offer")
    @source.update!(property: properties(:price), algorithm_value: "xpath=//p")
    assert SourceTests::CachedRun.sample_scope(@source).exists?(id: @webpage.id)
    assert_equal ["Price"], SourceTests::CachedRun.call(source: @source, webpage: @webpage).dig("result", "value")

    incompatible = Webpage.create!(website: @webpage.website, rdfs_class: rdfs_classes(:person),
      url: "https://example.org/cached-person", language: "en", rdf_uri: "footlight:cached-person")
    refute SourceTests::CachedRun.sample_scope(@source).exists?(id: incompatible.id)
    assert_raises(SourceTests::CachedRun::Unavailable) { SourceTests::CachedRun.call(source: @source, webpage: incompatible) }
  end

  test "absence and assertion failure remain distinct and later instructions are not executed" do
    @source.update!(algorithm_value: "absent_if_xpath=//p;xpath=//h1")
    receipt = SourceTests::CachedRun.call(source: @source, webpage: @webpage)
    assert_equal "completed_empty", receipt.fetch("outcome")
    assert_equal ["declared absent"], receipt.dig("steps", 0, "probe", "value", "result", "output")
    assert_equal 1, receipt.fetch("steps").size
    @source.update!(algorithm_value: "assert_xpath=//missing;xpath=//h1")
    receipt = SourceTests::CachedRun.call(source: @source, webpage: @webpage)
    assert_equal "aborted", receipt.fetch("outcome")
    assert receipt.dig("steps", 0, "error")
    assert_equal 1, receipt.fetch("steps").size
  end

  test "refuses changed input external instructions and wrong website before execution" do
    @source.update!(algorithm_value: "xpath=//h1")
    EventLifecycle::NoFetchSandbox.expects(:call).never
    assert_raises(SourceTests::CachedRun::Unavailable) do
      SourceTests::CachedRun.call(source: @source, webpage: @webpage, expected_fingerprint: "changed")
    end
    assert_raises(SourceTests::CachedRun::Unavailable) do
      SourceTests::CachedRun.call(source: @source, webpage: webpages(:two))
    end
    @source.update!(algorithm_value: "url=https://example.org/other;xpath=//p")
    assert_raises(SourceTests::CachedRun::Unavailable) { SourceTests::CachedRun.call(source: @source, webpage: @webpage) }
  end

  test "local instructions match the untraced runner on identical evidence" do
    [
      ['url_xpath=//a/@href;uri="footlight"', '<a href="/events/z">Z</a><a href="/events/chef-d-%C5%93uvre">A</a><a href="/events/z">Duplicate</a>'],
      ['json=$json["items"];ruby=$array.flatten;accumulate=$e.upcase', '{"items":["a","b"]}']
    ].each do |algorithm, html|
      @source.update!(algorithm_value: algorithm)
      document = @document.with(body: html)
      Distillator::CachedDocumentResolver.stubs(:call).returns(document)
      expected = Dsl::Core::AlgorithmRunner.new(url: @webpage.url, render_js: false,
        scrape_options: { seedurl: @webpage.website.seedurl }, tracer: Dsl::Tracing::NullTracer.new).run(algorithm, snapshot_html: html)
      assert_not_equal "abort_update", expected.first
      receipt = SourceTests::CachedRun.call(source: @source, webpage: @webpage)
      assert_equal "completed", receipt.fetch("outcome")
      assert_equal expected, receipt.dig("result", "value")
    end
  end

  test "ResourceList dependency executes same document and never uses saved URL cache" do
    resource_list = RdfsClass.find_or_create_by!(name: "ResourceList")
    url_property = Property.create!(rdfs_class: resource_list, label: "Webpage URL List", uri: "urn:cached-test:urls")
    uri_property = Property.create!(rdfs_class: resource_list, label: "URI List", uri: "urn:cached-test:uris")
    @webpage.update!(rdfs_class: resource_list)
    @source.update!(property: uri_property, algorithm_value: '%%RL-URL%%;uri="footlight"')
    url_source = @webpage.website.sources.create!(property: url_property, selected: true, algorithm_value: "url_xpath=//a/@href")
    sibling = Statement.create!(webpage: @webpage, source: url_source, selected_individual: true, status: "initial",
      cache: '["https://example.org/stale"]')
    html = '<a href="/events/z">Z</a><a href="/events/chef-d-%C5%93uvre">A</a><a href="/events/z">Duplicate</a>'
    Distillator::CachedDocumentResolver.stubs(:call).returns(@document.with(body: html))
    before = sibling.reload.attributes
    assert_no_difference ["Statement.count", "Source.count", "Webpage.count", "Distillator::FetchCache.count"] do
      receipt = SourceTests::CachedRun.call(source: @source, webpage: @webpage)
      assert_equal "completed", receipt.fetch("outcome")
      urls = %w[https://example.org/events/z https://example.org/events/chef-d-%C5%93uvre]
      assert_equal urls, receipt.dig("dependency", "result", "value")
      assert_equal urls, receipt.dig("steps", 0, "output", "value")
      assert_equal url_source.id, receipt.dig("dependency", "source_id")
      assert_equal urls.map { |url| "footlight:#{@webpage.website.seedurl}_#{url.split('/').last}" }, receipt.dig("result", "value")
      assert_equal before, sibling.reload.attributes

      url_source.update!(algorithm_value: "xpath=//missing")
      receipt = SourceTests::CachedRun.call(source: @source, webpage: @webpage)
      assert_equal "dependency_failed", receipt.fetch("outcome")
      assert_empty receipt.fetch("steps")
      assert_equal [], receipt.dig("dependency", "result", "value")
      assert_equal before, sibling.reload.attributes
    end
    url_source.update!(algorithm_value: "url=https://example.org/other;xpath=//a")
    EventLifecycle::NoFetchSandbox.expects(:call).never
    assert_raises(SourceTests::CachedRun::Unavailable) { SourceTests::CachedRun.call(source: @source, webpage: @webpage) }
  end

  test "unsaved DSL uses the same runner without modifying saved Source or Statements" do
    @source.update!(algorithm_value: "xpath=//h1")
    draft = "xpath=//p;ruby=$array.map(&:upcase)"
    before_source = @source.reload.attributes
    before_statement = statements(:one).reload.attributes
    assert_no_difference ["Source.count", "Statement.count", "Webpage.count", "Distillator::FetchCache.count"] do
      receipt = SourceTests::CachedRun.call(source: @source, webpage: @webpage, draft_algorithm: draft)
      assert_equal ["PRICE"], receipt.dig("result", "value")
      assert_equal "draft", receipt.fetch("algorithm_mode")
      assert_equal false, receipt.fetch("same_saved_instructions")
      assert_equal Digest::SHA256.hexdigest(draft), receipt.fetch("algorithm_digest")
      assert_equal Digest::SHA256.hexdigest(@source.algorithm_value), receipt.fetch("saved_algorithm_digest")
      assert_equal ["Title"], SourceTests::CachedRun.call(source: @source, webpage: @webpage).dig("result", "value")
      assert_raises(SourceTests::CachedRun::Unavailable) do
        SourceTests::CachedRun.call(source: @source, webpage: @webpage, draft_algorithm: "")
      end
    end
    assert_equal before_source, @source.reload.attributes
    assert_equal before_statement, statements(:one).reload.attributes
  end

  test "diagnostic distinguishes instruction boundary whitespace from an actual draft change" do
    @source.update!(algorithm_value: "xpath=//h1;\r\nruby=$array.map(&:upcase)")
    saved = @source.algorithm_value
    draft = "xpath=//h1\n;ruby=$array.map(&:upcase)\n"
    receipt = SourceTests::CachedRun.call(source: @source, webpage: @webpage, draft_algorithm: draft)
    assert_equal "draft", receipt.fetch("algorithm_mode")
    assert_equal true, receipt.fetch("same_saved_instructions")
    refute_equal receipt.fetch("saved_algorithm_digest"), receipt.fetch("algorithm_digest")
    assert_equal ["TITLE"], receipt.dig("result", "value")
    assert_equal saved, @source.reload.algorithm_value

    changed = SourceTests::CachedRun.call(source: @source, webpage: @webpage, draft_algorithm: "xpath=//h1;ruby=$array.map(&:downcase)")
    assert_equal false, changed.fetch("same_saved_instructions")
    assert_equal ["title"], changed.dig("result", "value")
  end

  test "short source traces retain intermediate URL lists and long traces keep a bounded value budget" do
    tracer_class = SourceTests::CachedRun::ReceiptTracer
    urls = (1..12).map { |i| "https://example.org/events/#{i}-#{'a' * 70}" }
    tracer = tracer_class.new(planned_steps: 2)
    tracer.step(step: 1, type: "ruby", code: "example", input: [], output: urls)
    assert_equal urls, tracer.events.first.dig(:output, "value")
    assert_equal 8_000, tracer_class.step_value_limit(2)
    assert_equal 700, tracer_class.step_value_limit(40)

    large = Array.new(1_000, "https://example.org/event")
    state = tracer_class.capture(large, limit: 700)
    refute state["complete"]
    assert_equal 1_000, state["collection_count"]
    assert_operator state.fetch("preview").bytesize, :<=, 700
    refute state.key?("value")
    refute tracer_class.capture("x" * 2_000).key?("collection_count")
  end

  test "large values are explicitly incomplete and small nested results are retained" do
    tracer = SourceTests::CachedRun::ReceiptTracer
    assert_equal [["39"], ["Regular"], "Paid"], tracer.capture([["39"], ["Regular"], "Paid"]).fetch("value")
    summary = tracer.capture("x" * 2000)
    refute summary.fetch("complete")
    assert_operator summary.fetch("preview").bytesize, :<=, 700
    refute summary.key?("value")
  end
end
