require "test_helper"

class ResourceLists::WebsiteStatusTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @website = Website.create!(name: "Workflow status", seedurl: "status-workflow-example", distillator_mode: "shadow")
    @event_class = RdfsClass.find_or_create_by!(name: "Event")
  end

  test "no run is not described as completed or in progress" do
    status = ResourceLists::WebsiteStatus.new(@website)
    assert_equal "Not run", status.attempt_label
    assert_nil status.last_success
    assert_nil status.acquired_count
    assert_nil status.discovered_count
    assert_equal 0, status.pending_count
    assert_equal :not_checked, status.configuration_state
  end

  test "latest failed attempt retains last successful evidence without hiding failure" do
    a = @website.webpages.create!(url: "https://example.org/fr/one", rdf_uri: "footlight:status-workflow_one",
      language: "fr", rdfs_class: @event_class, resource_list_refresh_requested_at: 10.minutes.ago,
      resource_list_refreshed_at: 9.minutes.ago)
    b = @website.webpages.create!(url: "https://example.org/en/one", rdf_uri: a.rdf_uri,
      language: "en", rdfs_class: @event_class, resource_list_refresh_requested_at: 10.minutes.ago,
      resource_list_refreshed_at: 9.minutes.ago)
    @website.resource_list_refresh_runs.create!(status: "imported_with_issues", completed_at: 8.minutes.ago,
      details: { "snapshot" => { "configuration_digest" => "original", "candidates" => [{ "discovered_url" => a.url }, { "discovered_url" => b.url }] },
        "acquired_webpage_ids" => [a.id, b.id], "held_candidates" => { "old" => "missing counterpart" } })
    @website.resource_list_refresh_runs.create!(status: "failed", error_message: "Endpoint unavailable")
    ResourceLists::DiscoveryConfiguration.stubs(:digest).with(@website).returns("changed")
    status = ResourceLists::WebsiteStatus.new(@website)
    assert_equal "Failed", status.attempt_label
    assert status.previous_success_retained?
    assert_equal :changed, status.configuration_state
    assert_equal 2, status.discovered_count
    assert_equal 2, status.acquired_count
    assert_equal 2, status.refreshed_count
    assert_equal 1, status.resolved_pairs
    assert_equal 1, status.held_count
  end

  test "failed discovery from an earlier configuration is history, not current danger" do
    failed = @website.resource_list_refresh_runs.create!(status: "failed", error_message: "FR Source missing",
      details: { "snapshot" => { "configuration_digest" => "old" } })
    ResourceLists::DiscoveryConfiguration.stubs(:digest).with(@website).returns("new")

    status = ResourceLists::WebsiteStatus.new(@website)
    assert status.superseded_failed_attempt?
    assert_equal "Discovery needed", status.attempt_label
    assert_equal "Failed (earlier configuration)", status.attempt_history_label
    assert_equal "review", status.attempt_tone
    assert_equal failed.id, status.latest_attempt.id
  end

  test "failed discovery with unknown fingerprint still requires attention" do
    @website.resource_list_refresh_runs.create!(status: "failed", error_message: "Source unavailable")
    status = ResourceLists::WebsiteStatus.new(@website)
    refute status.superseded_failed_attempt?
    assert_equal "Failed", status.attempt_label
    assert_equal "failed", status.attempt_tone
  end

  test "unresolved pages remain visible and a recent running attempt is not called successful" do
    page = @website.webpages.create!(url: "https://example.org/en/two", rdf_uri: "urn:private:two",
      language: "en", rdfs_class: @event_class, resource_list_identity_pending: true,
      resource_list_refresh_requested_at: Time.current)
    @website.resource_list_refresh_runs.create!(status: "running",
      details: { "acquired_webpage_ids" => [page.id], "snapshot" => { "candidates" => [{ "discovered_url" => page.url }] } })
    status = ResourceLists::WebsiteStatus.new(@website)
    assert_equal "Running", status.attempt_label
    assert_nil status.last_success
    assert_equal 1, status.pending_count
    assert_equal 1, status.outstanding_count
    assert_equal 0, status.refreshed_count
    assert_equal :not_checked, status.configuration_state
  end
end
