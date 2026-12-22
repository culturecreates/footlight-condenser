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

  test "shared classifier distinguishes incomplete post-import evidence from a reported failure" do
    record("DataID created: http://example.org/run#DataId")
    record("Passed SHACL")
    record("Artsdata import result: {:code=>504}")
    record("Artsdata post import SPARQLs result: incomplete receipt")
    report = Health::ArtsdataExportEvidence.call(website: @site)
    assert_equal "danger", report[:status]
    assert_equal "not_confirmed", report.dig(:stages, :import, :callback_outcome)
    assert_equal 504, report.dig(:stages, :import, :http_code)
    assert_equal "unverified", report.dig(:stages, :post_import, :status)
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

  test "latest version never absorbs delayed callback from a previous publication" do
    publications = %w[old new].map do |version|
      Distillator::Publication.create!(website: @site, artifact: @site.seedurl, version: version,
        dataset_uri: "http://kg.artsdata.ca/databus/culture-creates/footlight/#{@site.seedurl}/#{version}#Dataset",
        download_url: "https://example.org/#{version}.json", sha256: "a" * 64, byte_size: 2, eligible_event_count: 0,
        conversion_exclusion_count: 0, emitted_event_node_count: 0, submission_attempted_at: Time.current)
    end
    old, current = publications
    Message.create!(publication: current, artifact: @site.seedurl, message: "DataID created: #{current.data_id}")
    Message.create!(publication: current, artifact: @site.seedurl, message: "Passed SHACL")
    Message.create!(publication: old, artifact: @site.seedurl, message: "Artsdata import result: {:code=>204}")
    result = Health::ArtsdataExportEvidence.call(website: @site)
    assert_equal current.dataset_uri, result.dig(:publication, :dataset_uri)
    assert_equal "unverified", result.dig(:stages, :import, :status)
    assert_equal "passed", result.dig(:stages, :shacl, :status)
    assert_equal "publication_scoped_callbacks", result[:dataset_lineage]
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
  test "a fully successful older export does not validate a newer configured inventory" do
    travel_to Time.utc(2026, 11, 25, 18, 55) do
      record("DataID created: http://example.org/old-good#DataId")
      record("Passed SHACL")
      record('Artsdata import result: {:code=>204, :message=>""}')
      record('Artsdata post import SPARQLs result: {:code=>204, :msg=>"Successful SPARQLs: x. Failed SPARQLs: "}')
    end

    assessment = { confidence: { independent_inventory: true,
      inventory_evidence: { observed_at: "2026-12-03T06:42:35Z" } } }
    report = Health::ArtsdataExportEvidence.call(website: @site, assessment: assessment)
    assert_equal "good", report[:status] # Historical attempt itself passed
    assert_equal "predates_inventory", report[:evidence_relation]
    assert_equal Time.utc(2026, 12, 3, 6, 42, 35), report[:inventory_observed_at]
    assert_operator report[:last_stage_at], :<, report[:inventory_observed_at]
    assert_equal "passed", report.dig(:stages, :shacl, :status)
    assert_equal "passed", report.dig(:stages, :import, :status)
  end

  test "a later recorded export does not imply identity with the current snapshot" do
    record("DataID created: http://example.org/later#DataId")
    record("Passed SHACL")
    assessment = { confidence: { independent_inventory: true,
      inventory_evidence: { observed_at: 1.day.ago.iso8601 } } }

    assert_equal "unverified_lineage",
      Health::ArtsdataExportEvidence.call(website: @site, assessment: assessment)[:evidence_relation]
    assert_equal "unverified_lineage",
      Health::ArtsdataExportEvidence.call(website: @site)[:evidence_relation]
  end


end
