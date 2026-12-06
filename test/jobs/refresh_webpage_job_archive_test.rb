require "test_helper"

class RefreshWebpageJobArchiveTest < ActiveJob::TestCase
  test "a queued job skips an Event that became archived before execution" do
    website = Website.create!(name: "Queued archived Event", seedurl: "queued-archive-boundary",
      graph_name: "https://example.org/queued-archive-boundary", default_language: "en")
    webpage = Webpage.create!(website: website, url: "https://example.org/queued-archive-boundary/old",
      rdf_uri: "footlight:queued-archive-boundary-old", language: "en",
      rdfs_class: rdfs_classes(:one), archive_date: 12.hours.ago)
    # Compare against the PostgreSQL-stored timestamp, not the in-memory
    # nanosecond-precision value from create!.
    before = webpage.reload.updated_at

    Distillator::RefreshRunner.expects(:call).never
    Distillator::WebpageRemovalCandidate.expects(:call).never

    RefreshWebpageJob.perform_now(webpage.id)

    assert Webpage.exists?(webpage.id)
    assert_equal before, webpage.reload.updated_at
  end
end
