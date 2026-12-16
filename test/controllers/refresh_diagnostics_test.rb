require "test_helper"

class RefreshDiagnosticsTest < ActionDispatch::IntegrationTest
  setup do
    @site = websites(:one)
    @cycle = @site.refresh_cycles.create!(root_url: "https://example.org", status: "blocked", queue_completed_at: 1.hour.ago)
  end

  test "blocked cycle diagnostic shows task evidence and is read only" do
    webpage = @site.webpages.create!(url: "https://example.org/refresh-diagnostic", rdf_uri: "urn:refresh:diagnostic",
      language: "en", rdfs_class: rdfs_classes(:one))
    task = @cycle.tasks.create!(active_job_id: SecureRandom.uuid, job_class: "RefreshWebpageJob", status: "failed",
      job_payload: { arguments: [webpage.id], unrelated: "private-payload-marker" },
      error_message: "Recorded extraction error", retry_at: 1.hour.from_now)
    before = [@site.reload.attributes, @cycle.reload.attributes, task.reload.attributes]
    Distillator::RefreshRunner.expects(:call).never
    Distillator::FetchService.expects(:fetch_result).never
    ExportToArtsdataJob.expects(:perform_later).never
    get website_refresh_diagnostics_path(@site, cycle_id: @cycle.id)
    assert_response :success
    assert_select "[data-cycle-id='#{@cycle.id}'] h2", text: /Blocked/
    assert_select "[data-refresh-task-id='#{task.id}']", text: /Recorded extraction error/
    assert_select "[data-refresh-task-id='#{task.id}'] a[href=?]", webpage_path(webpage)
    assert_no_match(/private-payload-marker/, response.body)
    assert_select "main form", count: 0
    assert_equal before, [@site.reload.attributes, @cycle.reload.attributes, task.reload.attributes]
  end

  test "no tracked cycle displays scheduling evidence without inventing completion" do
    other = websites(:two)
    get website_refresh_diagnostics_path(other)
    assert_response :success
    assert_match(/No tracked processing cycle/, response.body)
  end

  test "foreign cycle cannot be inspected from another Website" do
    get website_refresh_diagnostics_path(websites(:two), cycle_id: @cycle.id)
    assert_response :not_found
  end
end
