require "test_helper"

class Health::PortfolioOperationsTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  test "operational queue excludes inactive template and test sites without hiding retained Messages" do
    active = Website.create!(name: "Active publisher", seedurl: "portfolio-live", default_language: "fr")
    inactive = Website.create!(name: "Inactive publisher", seedurl: "portfolio-retired", operational_status: "inactive", default_language: "fr")
    template = Website.create!(name: "Portfolio Template", seedurl: "portfolio-template", default_language: "fr")
    test_site = Website.create!(name: "Portfolio Test", seedurl: "portfolio-test", default_language: "fr")
    qa = Website.create!(name: "QA copy", seedurl: "portfolio-qa-copy", test_copy_of_website_id: active.id, default_language: "fr")
    sites = [active, inactive, template, test_site, qa]
    sites.each { |site| Message.create!(artifact: site.seedurl, message: "Artsdata import result: {:code=>422}") }
    result = Health::PortfolioOperations.call(websites: sites)
    assert_equal 1, result[:websites]
    assert_equal [active.id], result[:findings].pluck(:website_id)
    assert_equal 4, Health::ArtsdataAccounting.call(websites: sites)[:messages]
  end

  test "global priority and latest independent receipts without full assessment" do
    client = Website.create!(name: "Co-motion Laval", seedurl: "co-motion-ca", default_language: "fr")
    other = Website.create!(name: "Other", seedurl: "other-portfolio", default_language: "fr")
    stamp = Time.current
    Message.create!(artifact: client.seedurl, created_at: stamp - 2.hours, message: "Artsdata import result: {:code=>422}")
    Message.create!(artifact: client.seedurl, created_at: stamp - 1.hour, message: "Artsdata import result: {:code=>204}")
    post = Message.create!(artifact: client.seedurl, created_at: stamp - 1.hour,
      message: 'Artsdata post import SPARQLs result: {:code=>500, :msg=>"Failed SPARQLs: x"}')
    client.resource_list_refresh_runs.create!(status: "failed")
    other.resource_list_refresh_runs.create!(status: "failed")
    other.resource_list_refresh_runs.create!(status: "imported")
    Message.create!(artifact: other.seedurl, created_at: stamp, message: "Artsdata import result: {:code=>504}")
    Health::Assessment.expects(:routine).never
    Health::Assessment.expects(:call).never
    Health::ArtsdataAccounting.expects(:call).never
    result = Health::PortfolioOperations.call(websites: [other, client], as_of: stamp)
    assert_equal %w[post_import_callback import_callback collection_failed], result[:findings].pluck(:code)
    assert_equal [1, 1, 2], result[:findings].pluck(:priority)
    assert_equal [client.id, other.id, client.id], result[:findings].pluck(:website_id)
    assert_equal Rails.application.routes.url_helpers.message_path(post), result[:findings].first[:path]
    assert_equal "not_assessed", result[:statement_health]
    assert_equal "unverified", result[:system_health]
  end
end
