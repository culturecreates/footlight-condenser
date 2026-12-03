require "test_helper"

class ResourceLists::DiagnosticPairingPreviewTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  setup do
    @website = Website.create!(name: "Diagnostic pairing", seedurl: "diagnostic-pairing-com",
      graph_name: "https://example.org/diagnostic-pairing", default_language: "en", distillator_mode: "shadow")
    @details = {
      configuration_digest: ResourceLists::DiscoveryConfiguration.digest(@website),
      verdicts: { extraction: "passed", discovery: "unverified", pairing: "candidate_alignment",
        vetting: "pending", import: "not_authorized" },
      pages: %w[en fr].each_with_index.map do |language, i|
        { webpage_id: 1000 + i, language: language, status: "passed",
          results: {
            "Webpage URL List" => { values: ["https://example.org/#{language}/show"] },
            "URI List" => { values: ["http://kg.footlight.io/resource/diagnostic-pairing-com_shared"] },
            "RDF Class" => { values: ["Event"] }
          } }
      end
    }
  end

  def create_run(status: "passed", details: @details, completed_at: Time.current, website: @website)
    ResourceListTestRun.create!(website: website, status: status,
      details: details, started_at: 1.minute.ago, completed_at: completed_at)
  end

  test "recent passing run supplies candidate keys without authorizing import" do
    run = create_run
    result = ResourceLists::DiagnosticPairingPreview.call(website: @website, run: run)
    assert result
    assert_equal "comparison_ready", result.comparison.status
    assert_equal 1, result.comparison.rows.size
    assert_equal "candidate_pair", result.comparison.rows.first[:status]
    assert_equal false, result.comparison.import_authorized
    assert_equal false, result.comparison.inventory_authoritative
  end

  test "failed, stale or cross-website run cannot become a preview" do
    assert_nil ResourceLists::DiagnosticPairingPreview.call(website: @website, run: create_run(status: "failed"))
    assert_nil ResourceLists::DiagnosticPairingPreview.call(website: @website,
      run: create_run(completed_at: 49.hours.ago))
    other = Website.create!(name: "Other", seedurl: "other-diagnostic-pairing-com",
      graph_name: "https://example.org/other-diagnostic-pairing", default_language: "en")
    assert_nil ResourceLists::DiagnosticPairingPreview.call(website: @website,
      run: create_run(website: other))
  end

  test "incomplete diagnostic payload is not promoted to pairing" do
    broken = Marshal.load(Marshal.dump(@details))
    broken[:pages].last[:results]["URI List"][:values] = []
    assert_nil ResourceLists::DiagnosticPairingPreview.call(website: @website, run: create_run(details: broken))
  end

  test "configuration changes do not make a prior live diagnostic current" do
    run = create_run
    @website.update!(default_language: "fr")
    assert_nil ResourceLists::DiagnosticPairingPreview.call(website: @website, run: run)
    assert_equal "passed", run.reload.status, "historical evidence must not be rewritten"
  end

  test "legacy diagnostics without configuration proof remain historical only" do
    details = @details.except(:configuration_digest)
    assert_nil ResourceLists::DiagnosticPairingPreview.call(website: @website, run: create_run(details: details))
  end
end
