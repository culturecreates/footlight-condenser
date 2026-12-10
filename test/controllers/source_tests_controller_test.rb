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
    assert_select "form[action=?][method=post]", source_cached_test_path(@source)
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
    assert_select 'input[type=submit][value="Run cached test"]:not([disabled])'
    get source_cached_test_path(@source, webpage_id: @webpage.id)
    assert_response :success
    assert_select "select[name=webpage_id] option[value=?][selected]", @webpage.id.to_s
    post source_cached_test_path(@source), params: { webpage_id: webpages(:two).id }
    assert_response :not_found
  end

  test "POST displays receipt and repeat pins fingerprint without a session trace" do
    SourceTests::CachedRun.expects(:call).with(source: @source, webpage: @webpage, expected_fingerprint: nil).returns(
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
