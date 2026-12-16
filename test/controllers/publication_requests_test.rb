require "test_helper"

class PublicationRequestsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @previous_adapter = ActiveJob::Base.queue_adapter
    ActiveJob::Base.queue_adapter = :test
    clear_enqueued_jobs
    clear_performed_jobs
  end

  teardown do
    clear_enqueued_jobs
    clear_performed_jobs
    ActiveJob::Base.queue_adapter = @previous_adapter
  end

  test "legacy GET only redirects to JSON-LD inspection" do
    site = websites(:one)
    assert_no_difference("Distillator::RefreshCycle.count") do
      assert_no_enqueued_jobs(only: ExportToArtsdataJob) do
        get graphs_website_queue_path(seedurl: site.seedurl)
      end
    end
    assert_redirected_to graphs_website_path(seedurl: site.seedurl)
  end

  test "inactive override POST requires a Basic authenticated actor, not a supplied actor parameter" do
    site = websites(:one)
    site.update!(operational_status: "inactive")
    Distillator::PublicationPolicy.stubs(:production_environment?).returns(true)
    assert_no_difference("Distillator::RefreshCycle.count") do
      post graphs_website_queue_path(seedurl: site.seedurl), params: {
        override_inactive: "1", override_reason: "Approved", actor: "untrusted form value" }
      assert_response :forbidden
    end
    # Authentication is bypassed by the existing integration-test environment.
    # Supply the Basic username to exercise the actual actor extraction.
    headers = { "HTTP_AUTHORIZATION" => ActionController::HttpAuthentication::Basic.encode_credentials("operator", "fixture-password") }
    assert_difference("Distillator::RefreshCycle.count", 1) do
      post graphs_website_queue_path(seedurl: site.seedurl), params: {
        override_inactive: "1", override_reason: "Approved", actor: "untrusted form value" }, headers: headers
      assert_redirected_to website_path(site)
    end
    cycle = Distillator::RefreshCycle.find_by!(website: site)
    assert_equal "operator", cycle.publication_authorization.fetch("actor")
    assert_equal "inactive", site.reload.operational_status
    assert_enqueued_with(job: ExportToArtsdataJob, args: [site.seedurl, cycle.root_url, cycle.id])
  end

  test "test environment POST cannot request an external delivery" do
    site = websites(:one)
    assert_no_difference("Distillator::RefreshCycle.count") do
      post graphs_website_queue_path(seedurl: site.seedurl)
      assert_response :forbidden
    end
  end
end
