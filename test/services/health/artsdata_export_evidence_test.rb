require "test_helper"

class ArtsdataExportEvidenceTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @site = Website.create!(name: "Health export", seedurl: "health-export-evidence", default_language: "fr")
  end

  def record(text, artifact: @site.seedurl)
    Message.create!(artifact: artifact, message: text)
  end

  test "no DataID means unverified, even if old callback messages exist" do
    record("Failed SHACL with 42 violations")
    result = Health::ArtsdataExportEvidence.call(website: @site)
    assert_equal "unverified", result[:status]
    assert_nil result[:data_id]
  end

  test "one attempt tracks SHACL failures separately from successful imports" do
    registration = record("DataID created: http://kg.artsdata.ca/databus/culture-creates/footlight/health-export-evidence/2026-12-03#DataId")
    shacl = record("Failed SHACL https://github.com/culturecreates/artsdata-api/blob/main/app/services/shacl/shacl_artsdata.ttl with 2 violations in shapes: http://kg.artsdata.ca/shacl/NameSh, http://kg.artsdata.ca/shacl/StartDateSh for nodes: http://kg.footlight.io/resource/health-event-1, http://kg.footlight.io/resource/health-event-1")
    record('Artsdata import result: {:code=>204, :message=>""}')
    record('Artsdata post import SPARQLs result: {:code=>204, :msg=>"Successful SPARQLs: a. Failed SPARQLs: "}')
    record("Passed SHACL", artifact: "another-site")

    report = Health::ArtsdataExportEvidence.call(website: @site)
    assert_equal registration.id, report[:registration_message_id]
    assert_equal "caution", report[:status]
    assert_equal "failed", report.dig(:stages, :shacl, :status)
    assert_equal shacl.id, report.dig(:stages, :shacl, :message_id)
    assert_equal 2, report.dig(:stages, :shacl, :violations)
    assert_equal 2, report.dig(:stages, :shacl, :shapes).size
    assert_equal 1, report.dig(:stages, :shacl, :node_count)
    assert_equal "passed", report.dig(:stages, :import, :status)
    assert_equal "passed", report.dig(:stages, :post_import, :status)
  end

  test "latest DataID prevents stale failure and stale import attribution" do
    record("DataID created: http://example.org/old#DataId")
    record("Failed SHACL with 8 violations in shapes: http://kg.artsdata.ca/shacl/NameSh for nodes: http://kg.footlight.io/resource/old")
    record('Artsdata import result: {:code=>204, :message=>""}')
    record("DataID created: http://example.org/new#DataId")
    record("Passed SHACL https://example.org/shapes.ttl")

    result = Health::ArtsdataExportEvidence.call(website: @site)
    assert_equal "http://example.org/new#DataId", result[:data_id]
    assert_equal "passed", result.dig(:stages, :shacl, :status)
    assert_equal "unverified", result.dig(:stages, :import, :status)
    assert_equal "unverified", result[:status]
  end

  test "post import errors remain separate from SHACL conformance" do
    record("DataID created: http://example.org/run#DataId")
    record("Passed SHACL https://example.org/shapes.ttl")
    record('Artsdata import result: {:code=>204, :message=>""}')
    record('Artsdata post import SPARQLs result: {:code=>204, :msg=>"Failed SPARQLs: fix_venue"}')
    report = Health::ArtsdataExportEvidence.call(website: @site)
    assert_equal "failed", report.dig(:stages, :post_import, :status)
    assert_equal "danger", report[:status]
  end
end
