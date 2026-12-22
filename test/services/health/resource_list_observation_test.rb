require "test_helper"

class Health::ResourceListObservationTest < ActiveSupport::TestCase
  include HealthFixtures
  self.fixture_table_names = []
  setup do
    travel_to Time.current.change(usec: 0)
    build_health_site
  end

  def resource_list(number, status: "ok", failed: false, urls: [])
    klass = RdfsClass.find_or_create_by!(name: "ResourceList")
    @rl_sources ||= ["RDF Class", "Webpage URL List", "URI List"].to_h do |label|
      property = Property.create!(rdfs_class: klass, label: label, uri: "urn:health-rl:#{label.parameterize}")
      [label, @site.sources.create!(property: property, selected: true, language: "",
        algorithm_value: label == "RDF Class" ? "manual=Event" : "xpath=//li")]
    end
    page = @site.webpages.create!(url: "https://example.org/calendar?page=#{number}", language: "fr",
      rdfs_class: klass, rdf_uri: "urn:health-list:#{number}")
    stamp = Time.current.utc.iso8601(6)
    page.statements.create!(source: @rl_sources.fetch("RDF Class"), selected_individual: true, status: "ok", cache: "Event", cache_refreshed: Time.current)
    { "Webpage URL List" => urls, "URI List" => urls.map { |url| "urn:health-event:#{url}" } }.each do |label, values|
      page.statements.create!(source: @rl_sources.fetch(label), selected_individual: true, manual: false,
        status: status, status_origin: "condenser_refresh", cache: JSON.generate(values), cache_refreshed: Time.current,
        fetch_provenance: { saved: { result: "saved", recorded_at: stamp },
          attempt: { result: failed ? "failed" : "saved", recorded_at: stamp, primary: { result: "ok" } } })
    end
    page
  end

  test "task completion, retained values, review, verified empty, and coordinated candidate counts stay separate" do
    verified = resource_list(1, urls: ["https://example.org/event-one"])
    unreviewed = resource_list(2, status: "initial", urls: ["https://example.org/event-two"])
    failed = resource_list(3, failed: true, urls: ["https://example.org/event-three"])
    empty = resource_list(4)
    # The usual refresh callback must preserve the operator's initial review state.
    assert_equal ["initial", "initial"], unreviewed.statements.where(source_id: @rl_sources.values_at("Webpage URL List", "URI List").map(&:id)).pluck(:status)
    operation = @site.refresh_cycles.create!(root_url: "https://example.org", operation_kind: "refresh_only",
      status: "running", refresh_stage: "webpages", queue_completed_at: Time.current)
    [verified, unreviewed, failed, empty].each do |page|
      operation.tasks.create!(active_job_id: SecureRandom.uuid, job_class: "RefreshWebpageJob",
        status: page == failed ? "completed_with_issues" : "succeeded", completed_at: Time.current,
        job_payload: { "arguments" => [page.id, "resource_list"] })
    end
    collection = @site.resource_list_refresh_runs.create!(status: "failed", completed_at: Time.current,
      details: { snapshot: { status: "complete_capture", configuration_digest: "test", candidates: [{}, {}, {}], pages: [{}, {}] } })
    Distillator::FetchService.expects(:fetch_result).never
    ExportToArtsdataJob.expects(:perform_later).never
    assert_no_difference ["Statement.count", "MonitoringIssue.count", "Distillator::RefreshTask.count"] do
      result = Health::ResourceListObservation.call(website: @site)
      assert_equal [4, 4, 2, 2, 1, 1], result.values_at(:configured_list_count, :event_list_count, :verified_event_list_count,
        :event_lists_not_verified, :failed_list_count, :verified_empty_event_list_count)
      assert_equal [4, 3, 1, 0], result[:ordinary_roots].values_at(:registered_lists, :completed_lists, :failed_lists, :unresolved_lists)
      assert_equal 1, result[:qualified_url_occurrences]
      assert_equal "unverified", result[:publisher_inventory]
      assert_equal [collection.id, "failed", "complete_capture", 3, 2],
        result[:collection].values_at(:id, :status, :snapshot_status, :candidate_count, :captured_page_count)
      rows = result[:lists].index_by { |list| list[:webpage_id] }
      assert_equal "unreviewed_discovery_list", rows.fetch(unreviewed.id)[:reason].to_s
      assert_equal "completed", rows.fetch(unreviewed.id).dig(:root, :state)
      assert_equal "extraction_failed", rows.fetch(failed.id).dig(:root, :state)
      assert_nil Health::ResourceListObservation.compact(result)[:lists]
      assert_equal Time.current.utc.iso8601(6), result[:latest_verified_pair_at]
    end
  end

  test "an unselected failed discovery Source does not change the selected list observation" do
    page = resource_list(1, urls: ["https://example.org/event-one"])
    source = @site.sources.create!(property: @rl_sources.fetch("Webpage URL List").property, selected: false,
      language: "", algorithm_value: "xpath=//unused")
    page.statements.create!(source: source, selected_individual: false, manual: false, status: "problem",
      fetch_provenance: { attempt: { result: "failed", recorded_at: Time.current.utc.iso8601(6), primary: { result: "abort" } } })
    result = Health::ResourceListObservation.call(website: @site)
    assert_equal [1, 0, 0], result.values_at(:verified_event_list_count, :event_lists_not_verified, :failed_list_count)
    assert_equal 1, result[:qualified_url_occurrences]
  end

  test "unknown coverage is not zero verified URLs and no lists is explicit" do
    result = Health::ResourceListObservation.call(website: @site)
    assert_equal [0, 0, "no_discovery_lists"], result.values_at(:configured_list_count, :event_list_count, :event_inventory_status)
    assert_nil result[:qualified_url_occurrences]
    assert_nil result[:latest_verified_pair_at]
    assert_nil result[:ordinary_roots]
  end
end
