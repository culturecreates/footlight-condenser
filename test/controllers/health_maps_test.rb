require "test_helper"

class HealthMapsTest < ActionDispatch::IntegrationTest
  setup { @site = websites(:one) }

  test "connected map is read only and blocked refresh opens the exact diagnostics" do
    cycle = @site.refresh_cycles.create!(root_url: "https://example.org", status: "blocked", queue_completed_at: 1.hour.ago)
    cycle.tasks.create!(active_job_id: SecureRandom.uuid, job_class: "RefreshWebpageJob", status: "failed")
    before = [@site.reload.attributes, cycle.reload.attributes]
    Distillator::RefreshRunner.expects(:call).never
    Distillator::FetchService.expects(:fetch_result).never
    ExportToArtsdataJob.expects(:perform_later).never
    get website_health_map_path(@site)
    assert_response :success
    assert_select "svg .health-map-zone", count: 4
    assert_select "svg [data-map-node=refresh].health-map--danger"
    assert_select "svg [data-map-connector=refresh][d^='M560 400 L']"
    assert_select "svg [data-map-node=artsdata] polygon.health-map-disc"
    assert_select "svg .health-map-hub-ring"
    assert_select "details.operator-context-disclosure", count: 1
    assert_select "[data-map-detail=refresh] a[href=?]", website_refresh_diagnostics_path(@site, cycle_id: cycle.id), text: "Inspect evidence"
    assert_select "[data-map-detail=refresh] form", count: 0
    assert_select "[data-map-detail=artsdata] a[href=?]", messages_path(seedurl: @site.seedurl)
    assert_select "[data-map-detail=events] a[href=?]", website_guided_review_path(@site)
    assert_select "main form[action*='website_queue']", count: 0
    get website_health_map_path(@site, focus: "refresh")
    assert_response :success
    assert_select "svg [data-map-node=task-failed]"
    assert_equal before, [@site.reload.attributes, cycle.reload.attributes]
  end

  test "no outstanding cycle offers only explicit refresh-only post and safe navigation" do
    assert_no_difference ["Distillator::RefreshCycle.count", "Statement.count"] do
      get website_health_map_path(@site)
      assert_response :success
    end
    assert_select "[data-map-detail=refresh] form[method=post][action=?]", refresh_only_batch_jobs_path(seedurl: @site.seedurl)
    assert_select "[data-map-detail=statements] a[href=?]", sources_path(seedurl: @site.seedurl)
    get website_health_map_path(@site, focus: "not-a-domain")
    assert_response :bad_request
  end
end
