require "test_helper"

class BatchJobsControllerTest < ActionDispatch::IntegrationTest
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

    jobs = []
    RefreshWebpageJob.stubs(:perform_later).with { |id| jobs << id; true }

    get refresh_webpages_batch_jobs_path(seedurl: website.seedurl)

    assert_redirected_to website_path(website)
    assert_equal [current.id, place.id].sort, jobs.sort
    assert_not_includes jobs, old.id
    assert Webpage.exists?(old.id)
    assert_match(/Created batch jobs for 2 webpages/, flash[:notice].to_s)
  end
end
