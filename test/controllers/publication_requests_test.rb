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

  test "test environment POST cannot request an external delivery" do
    site = websites(:one)
    assert_no_difference("Distillator::RefreshCycle.count") do
      post graphs_website_queue_path(seedurl: site.seedurl)
      assert_response :forbidden
    end
  end
end
