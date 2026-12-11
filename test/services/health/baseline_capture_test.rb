require "test_helper"

class Health::BaselineCaptureTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup { build_health_site }

  test "initial observed baseline retains impaired evidence and compact versioned measurements" do
    page = health_event(1, dates: false)
    health_inventory([page.url])
    baseline = Health::BaselineCapture.call(website: @site)
    payload = baseline.reload.payload
    assert_equal ["initial_observed", false, "unverified"], payload.values_at("kind", "verified_healthy", "publisher_origin_currency")
    assert_equal 1, payload.dig("resource_counts", "event")
    assert_equal [0, 1, 1], payload.dig("measurements", "events.temporal_resolution").values_at("numerator", "denominator", "definition_version")
    assert_equal 1, payload.dig("cohorts", "temporally_unresolved_resources")
    assert_equal "unverified", payload.dig("delivery", "status")
    assert_equal Health::BaselinePayload::VERSION, baseline.payload_version
    refute_includes payload.to_json, page.url
    refute_includes payload.to_json, "manual=unused"
    assert_operator payload.to_json.bytesize, :<, 16_384
  end

  test "repeat capture preserves the first baseline despite population and configuration changes" do
    health_event(1)
    original = Health::BaselineCapture.call(website: @site)
    health_event(2)
    @sources.fetch(@title_property).update!(algorithm_value: "manual=changed")
    again = Health::BaselineCapture.call(website: @site)
    assert_equal original.id, again.id
    assert_equal 1, again.payload.dig("resource_counts", "event")
    assert_equal 1, HealthBaseline.where(website: @site).count
    original_payload = again.payload.deep_dup
    replacement = original_payload.merge("attention_state" => "changed-for-test")
    assert_raises(ActiveRecord::ReadOnlyRecord) { again.update!(payload: replacement) }
    assert_equal original_payload, again.reload.payload
  end

  test "strict assessment failure leaves no initial baseline" do
    Health::Assessment.expects(:call).raises(StandardError, "unavailable")
    assert_raises(StandardError) { Health::BaselineCapture.call(website: @site) }
    assert_empty HealthBaseline.where(website: @site)
  end

  test "configuration changed during capture cannot establish a baseline" do
    digest = ResourceLists::DiscoveryConfiguration.digest(@site)
    report = Health::Assessment.call(website: @site)
    ResourceLists::DiscoveryConfiguration.expects(:digest).with(@site).returns(digest, "changed").twice
    Health::Assessment.expects(:call).returns(report)
    assert_raises(Health::BaselineCapture::ConfigurationChanged) { Health::BaselineCapture.call(website: @site) }
    assert_empty HealthBaseline.where(website: @site)
  end

  test "QA reference is explicitly not subject to Artsdata obligation" do
    original = Website.create!(name: "Original", seedurl: "original")
    @site.update!(test_copy_of_website: original)
    baseline = Health::BaselineCapture.call(website: @site)
    assert_equal true, baseline.payload.dig("settings", "qa_copy")
    assert_equal "not_applicable", baseline.payload.dig("delivery", "status")
    assert_equal 0, baseline.payload.dig("resource_counts", "event")
  end
end
