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

  test "large values are explicitly incomplete and small nested results are retained" do
    tracer = SourceTests::CachedRun::ReceiptTracer
    assert_equal [["39"], ["Regular"], "Paid"], tracer.capture([["39"], ["Regular"], "Paid"]).fetch("value")
    summary = tracer.capture("x" * 2000)
    refute summary.fetch("complete")
    assert_operator summary.fetch("preview").bytesize, :<=, 700
    refute summary.key?("value")
  end
end
