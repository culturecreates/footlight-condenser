require "test_helper"

class SourceTestsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @source = sources(:one)
    @webpage = webpages(:one)
  end

  test "GET is inspection only and POST scopes the selected webpage" do
    SourceTests::CachedRun.expects(:call).never
    get source_cached_test_path(@source, webpage_id: @webpage.id)
    assert_response :success
    assert_equal "same-origin", response.headers["Referrer-Policy"]
    assert_select "form[action=?][method=post][data-turbo=false]", source_cached_test_path(@source)
    assert_select "select[name=webpage_id] option[value=?]", @webpage.id.to_s
    post source_cached_test_path(@source), params: { webpage_id: webpages(:two).id }
    assert_response :not_found
    get source_cached_test_path(@source, webpage_id: webpages(:two).id)
    assert_response :not_found
    post source_cached_test_path(@source), params: {}
    assert_response :not_found
    get source_cached_test_path(-1)
    assert_response :not_found
  end

  test "Offer Source can choose Event samples including its existing Statement" do
    Property.create!(rdfs_class: @webpage.rdfs_class, label: "Test offer", value_datatype: "bnode", expected_class: "Offer")
    @source.update!(property: properties(:price))
    SourceTests::CachedRun.expects(:call).never
    get source_cached_test_path(@source)
    assert_response :success
    assert_select "select[name=webpage_id] option[value=?][selected]", @webpage.id.to_s
    assert_select 'button[name=document_mode][value=cached]:not([disabled])'
    assert_select 'button[name=document_mode][value=fresh]:not([disabled])'
    get source_cached_test_path(@source, webpage_id: @webpage.id)
    assert_response :success
    assert_select "select[name=webpage_id] option[value=?][selected]", @webpage.id.to_s
    post source_cached_test_path(@source), params: { webpage_id: webpages(:two).id }
    assert_response :not_found
  end

  test "pipeline displays each shared state once and preserves genuinely different input" do
    capture = SourceTests::CachedRun::ReceiptTracer.method(:capture)
    empty = capture.call([])
    first = capture.call(["intermediate value"])
    second = capture.call(["distinct input"])
    final = capture.call(["final value"])
    steps = [
      { "step" => 1, "type" => "xpath", "code" => "//h1", "input" => empty, "output" => first },
      { "step" => 2, "type" => "ruby", "code" => "$array", "input" => first, "output" => first },
      { "step" => 3, "type" => "ruby", "code" => "$array", "input" => second, "output" => final }
    ]
    SourceTests::CachedRun.expects(:call).returns(
      { "outcome" => "completed", "result" => final, "steps" => steps, "planned_steps" => 3,
        "document_id" => 42, "document_observed_at" => "2026-12-10T00:00:00Z",
        "document_namespace" => "shared_read_only", "document_fingerprint" => "fixture" })
    post source_cached_test_path(@source), params: { webpage_id: @webpage.id }
    assert_response :success
    assert_equal "same-origin", response.headers["Referrer-Policy"]
    assert_select ".cached-test-instruction", 3
    assert_select ".cached-test-state summary", text: /Input to step 2/, count: 0
    assert_select ".cached-test-state summary", text: /Input to step 3/, count: 1
    assert_select "#cached-test-final-result .cached-test-state[open]", 1
    assert_select ".cached-test-state summary", text: "After step 3", count: 0
  end

  test "POST displays receipt and repeat pins fingerprint without a session trace" do
    SourceTests::CachedRun.expects(:call).with(source: @source, webpage: @webpage, expected_fingerprint: nil, document_mode: "cached", snapshot_token: nil, retain_document: true).returns(
      { "outcome" => "completed", "result" => { "complete" => true, "value" => ["Title"] }, "steps" => [],
        "document_id" => 42, "document_observed_at" => "2026-12-10T00:00:00Z", "document_namespace" => "shared_read_only",
        "document_fingerprint" => "fixture-fingerprint", "planned_steps" => 1 })
    post source_cached_test_path(@source), params: { webpage_id: @webpage.id }
    assert_response :success
    assert_select "input[name=document_fingerprint][value=fixture-fingerprint]"
    assert_includes response.body, "Extraction result"
    assert_nil session[:dsl_trace]
  end
end
