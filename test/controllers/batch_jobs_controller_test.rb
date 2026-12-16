require "test_helper"

class BatchJobsControllerTest < ActionDispatch::IntegrationTest
  test "refresh-only is an explicit POST returning a tracked operation" do
    website = websites(:one)
    cycle = Distillator::RefreshCycle.create!(website: website, root_url: "https://condenser.example",
      operation_kind: "refresh_only", refresh_stage: "discovery", status: "running")
    Distillator::RefreshCycle.expects(:request_refresh_only!).with do |website:, root_url:|
      website.id == cycle.website_id && root_url.present?
    end.returns(cycle)
    post refresh_only_batch_jobs_path(seedurl: website.seedurl), as: :json
    assert_response :accepted
    assert_equal cycle.id, JSON.parse(response.body).fetch("cycle_id")
    assert_equal "refresh_only", JSON.parse(response.body).fetch("operation_kind")
  end

  test "routine refresh all webpages skips archived Events but preserves other classes" do
    website = Website.create!(name: "Batch archive site", seedurl: "batch-archive-site",
      graph_name: "https://example.org/batch-archive-site", default_language: "en")
    old = Webpage.create!(website: website, url: "https://example.org/batch/old",
      rdf_uri: "footlight:batch-archive-old", language: "en", rdfs_class: rdfs_classes(:one),
      archive_date: 2.days.ago)
    current = Webpage.create!(website: website, url: "https://example.org/batch/current",
      rdf_uri: "footlight:batch-archive-current", language: "en", rdfs_class: rdfs_classes(:one),
      archive_date: 2.days.from_now)
    place = Webpage.create!(website: website, url: "https://example.org/batch/place",
      rdf_uri: "footlight:batch-archive-place", language: "en", rdfs_class: rdfs_classes(:place),
      archive_date: 2.days.ago)

    RefreshWebpageJob.expects(:perform_later).with(current.id).once
    RefreshWebpageJob.expects(:perform_later).with(place.id).once

    get refresh_webpages_batch_jobs_path(seedurl: website.seedurl)

    assert_redirected_to website_path(website)
    assert Webpage.exists?(old.id)
    assert_match(/Created batch jobs for 2 webpages/, flash[:notice].to_s)
  end
end
