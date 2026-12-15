require "test_helper"

class PublicationRequestsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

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
