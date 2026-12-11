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

  test "opening draft workspace is inspection only and retains unsaved text" do
    draft = "xpath=//h1;\nruby=$array.map(&:upcase)"
    before = @source.reload.attributes
    SourceTests::CachedRun.expects(:call).never
    post source_cached_test_path(@source), params: { prepare_draft: "1", draft_algorithm: draft, webpage_id: @webpage.id }
    assert_response :success
    assert_select "textarea[name=draft_algorithm]", text: draft
    assert_select "select[name=webpage_id] option[value=?][selected]", @webpage.id.to_s
    assert_equal before, @source.reload.attributes
  end

  test "draft run passes current editor text and pinned evidence without saving" do
    draft = "xpath=//h2"
    before = @source.reload.attributes
    SourceTests::CachedRun.expects(:call).with(source: @source, webpage: @webpage, expected_fingerprint: nil,
      document_mode: "repeat_cached", snapshot_token: "pinned-cache", retain_document: true, draft_algorithm: draft).returns(
      { "outcome" => "completed", "result" => { "complete" => true, "value" => ["Draft"] }, "steps" => [],
        "planned_steps" => 1, "document_id" => 42, "document_observed_at" => "2026-12-10T00:00:00Z",
        "document_namespace" => "shared_read_only", "document_fingerprint" => "fixture",
        "document_mode" => "cached", "snapshot_token" => "pinned-cache", "algorithm_mode" => "draft" })
    post source_cached_test_path(@source), params: { webpage_id: @webpage.id, draft_algorithm: draft,
      document_mode: "repeat_cached", cached_snapshot_token: "pinned-cache", fresh_snapshot_token: "pinned-fresh" }
    assert_response :success
    assert_select "textarea[name=draft_algorithm]", text: draft
    assert_select "input[name=fresh_snapshot_token][value=pinned-fresh]"
    assert_select "input[name=snapshot_token][value=pinned-cache]"
    assert_select "button[name=document_mode][value=repeat]", text: "Rerun same document", count: 1
    assert_includes response.body, "unsaved draft DSL"
    assert_equal before, @source.reload.attributes
  end

  test "formatting-only draft receipt identifies unchanged saved instructions" do
    draft = "xpath=//h1\n"
    SourceTests::CachedRun.expects(:call).with(source: @source, webpage: @webpage, expected_fingerprint: nil,
      document_mode: "cached", snapshot_token: nil, retain_document: true, draft_algorithm: draft).returns(
      { "outcome" => "completed", "result" => { "complete" => true, "value" => ["Title"] }, "steps" => [],
        "planned_steps" => 1, "document_id" => 42, "document_observed_at" => "2026-12-10T00:00:00Z",
        "document_namespace" => "shared_read_only", "document_fingerprint" => "fixture",
        "document_mode" => "cached", "algorithm_mode" => "draft", "same_saved_instructions" => true })
    post source_cached_test_path(@source), params: { webpage_id: @webpage.id, draft_algorithm: draft, inline: "1" }
    assert_response :success
    assert_select ".cached-test-overview span", text: "same saved instructions (formatting differs)", count: 1
    refute_includes response.body, "unsaved draft DSL"
  end

  test "inline test returns only trace and snapshot handles, never another editor or save form" do
    draft = "xpath=//h2"
    before = @source.reload.attributes
    SourceTests::CachedRun.expects(:call).with(source: @source, webpage: @webpage, expected_fingerprint: nil,
      document_mode: "cached", snapshot_token: nil, retain_document: true, draft_algorithm: draft).returns(
      { "outcome" => "completed", "result" => { "complete" => true, "value" => ["Draft"] }, "steps" => [],
        "planned_steps" => 1, "document_id" => 42, "document_observed_at" => "2026-12-10T00:00:00Z",
        "document_namespace" => "shared_read_only", "document_fingerprint" => "fixture",
        "document_mode" => "cached", "snapshot_token" => "pinned-cache", "algorithm_mode" => "draft" })
    post source_cached_test_path(@source), params: { webpage_id: @webpage.id, draft_algorithm: draft,
      inline: "1", document_mode: "cached", fresh_snapshot_token: "pinned-fresh" }
    assert_response :success
    assert_select "[data-source-test-response][data-cached-token=pinned-cache][data-fresh-token=pinned-fresh][data-active-token=pinned-cache][data-document-fingerprint=fixture]", 1
    assert_select "#cached-test-final-result", 1
    # Rails' HTML assertion parser may synthesize html/body around a fragment.
    assert_select "form, textarea", 0
    refute_match(/<!doctype\s+html|<html(?:\s|>)|<body(?:\s|>)/i, response.body)
    fragment = Nokogiri::HTML.fragment(response.body)
    assert_equal 1, fragment.element_children.size
    assert fragment.element_children.first.key?("data-source-test-response")
    assert_equal before, @source.reload.attributes

    post source_cached_test_path(@source), params: { webpage_id: @webpage.id, inline: "1", draft_algorithm: { code: "ruby=1" } }
    assert_response :unprocessable_entity
    assert_select "[data-source-test-response] [role=alert]", 1
    assert_select "form, textarea", 0
  end

  test "comparison response uses the same scoped diagnostic execution and does not save" do
    before = @source.reload.attributes
    before_statement = statements(:one).reload.attributes
    receipt = { "webpage_id" => @webpage.id, "outcome" => "completed", "result" => { "complete" => true, "value" => ["control"] },
      "document_mode" => "cached", "snapshot_token" => "comparison-pin", "steps" => [] }
    SourceTests::CachedRun.expects(:call).with(source: @source, webpage: @webpage, expected_fingerprint: nil,
      document_mode: "cached", snapshot_token: nil, retain_document: true, draft_algorithm: "xpath=//h1").returns(receipt)
    post source_cached_test_path(@source), params: { comparison: "1", webpage_id: @webpage.id, draft_algorithm: "xpath=//h1" }
    assert_response :success
    assert_equal receipt, JSON.parse(response.body).fetch("receipt")
    assert_equal "comparison-pin", JSON.parse(response.body).fetch("cached_token")
    assert_equal before, @source.reload.attributes
    assert_equal before_statement, statements(:one).reload.attributes
    post source_cached_test_path(@source), params: { comparison: "1", webpage_id: webpages(:two).id, draft_algorithm: "xpath=//h1" }
    assert_response :not_found
  end

  test "comparison distinguishes acquisition snapshot and diagnostic failures" do
    [
      [SourceTests::CachedRun::AcquisitionUnavailable, "acquisition"],
      [SourceTests::CachedRun::SnapshotUnavailable, "snapshot"],
      [SourceTests::CachedRun::Unavailable, "diagnostic"]
    ].each do |exception, kind|
      SourceTests::CachedRun.expects(:call).raises(exception, "Unavailable evidence")
      post source_cached_test_path(@source), params: { comparison: "1", webpage_id: @webpage.id, draft_algorithm: "xpath=//h1" }
      assert_response :unprocessable_entity
      assert_equal kind, JSON.parse(response.body).fetch("failure_kind")
    end
  end

  test "invalid draft requests do not execute DSL" do
    SourceTests::CachedRun.expects(:call).never
    post source_cached_test_path(@source), params: { webpage_id: @webpage.id, draft_algorithm: { code: "ruby=1" } }
    assert_response :unprocessable_entity
    post source_cached_test_path(@source), params: { webpage_id: @webpage.id, draft_algorithm: "x" * (SourceTests::CachedRun::MAX_ALGORITHM_BYTES + 1) }
    assert_response :unprocessable_entity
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
    assert_select ".cached-test-start code", text: "[]"
    assert_select ".cached-test-overview-line > details.cached-test-evidence-inline:not([open]) > summary[title]", 1
    assert_select ".cached-test-code-line", 3
    assert_select "#cached-test-final-result pre", text: '["final value"]'
  end

  test "inline trace maps each execution group and verified final value to its source slot" do
    capture = SourceTests::CachedRun::ReceiptTracer.method(:capture)
    empty = capture.call([])
    value = capture.call(["Title"])
    partial = capture.call(["x" * 800])
    steps = [
      { "step" => 1, "source_slot" => 2, "type" => "xpath", "code" => "//h1", "input" => empty, "output" => partial },
      { "step" => 2, "source_slot" => 2, "type" => "ruby", "code" => "$array", "input" => partial, "output" => value }
    ]
    SourceTests::CachedRun.expects(:call).returns(
      { "outcome" => "completed", "result" => value, "steps" => steps, "planned_steps" => 2,
        "document_id" => 42, "document_observed_at" => "2026-12-10T00:00:00Z",
        "document_namespace" => "shared_read_only", "document_fingerprint" => "fixture" })
    post source_cached_test_path(@source), params: { webpage_id: @webpage.id, inline: "1" }
    assert_response :success
    assert_select ".cached-test-step-group[data-result-slot='2']", 2
    assert_select "button[data-jump-slot='2'][type=button]", 2
    assert_select ".cached-test-step-group[data-result-slot='2'] #cached-test-final-result", 1
    assert_select ".cached-test-code:not([open])", 2
    assert_select ".cached-test-step-group .cached-test-visible-value pre", 2
    assert_select ".cached-test-visible-value .cached-test-secondary", text: /Partial preview/, count: 1
    assert_select "#cached-test-final-result .cached-test-visible-value pre", text: '["Title"]'
    assert_select ".cached-test-start", 0
  end

  test "long intermediate values and multiline instructions collapse but errors stay open" do
    capture = SourceTests::CachedRun::ReceiptTracer.method(:capture)
    empty = capture.call([])
    large = capture.call(["x" * 300])
    error = capture.call({ error: "Assertion failed" })
    steps = [
      { "step" => 1, "type" => "ruby", "code" => "\nvalue = 'x' * 300\n[value]", "input" => empty, "output" => large },
      { "step" => 2, "type" => "assert_ruby", "code" => "\nfalse", "input" => large, "output" => empty, "error" => error }
    ]
    SourceTests::CachedRun.expects(:call).returns(
      { "outcome" => "aborted", "result" => capture.call(["abort_update", { error: "Assertion failed" }]),
        "steps" => steps, "planned_steps" => 2, "document_id" => 42,
        "document_observed_at" => "2026-12-10T00:00:00Z", "document_namespace" => "shared_read_only", "document_fingerprint" => "fixture" })
    post source_cached_test_path(@source), params: { webpage_id: @webpage.id, inline: "1" }
    assert_response :success
    assert_select ".cached-test-instruction[data-step='1'] details.cached-test-code:not([open])", 1
    assert_select ".cached-test-instruction[data-step='2'] details.cached-test-code[open]", 1
    assert_select ".cached-test-state[open] summary", text: "After step 1", count: 1
    assert_select ".cached-test-instruction[data-step='2'] .cached-test-state[open] summary", text: "Error", count: 1
    assert_select "#cached-test-final-result .cached-test-state[open]", 1
  end

  test "POST displays receipt and repeat pins fingerprint without a session trace" do
    SourceTests::CachedRun.expects(:call).with(source: @source, webpage: @webpage, expected_fingerprint: nil, document_mode: "cached", snapshot_token: nil, retain_document: true, draft_algorithm: nil).returns(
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
