# frozen_string_literal: true

require "test_helper"
require_relative "../../../script/support/bilingual_acceptance/qa_trial"
require_relative "../../../script/support/bilingual_acceptance/primary_key_audit"

class QaSitemapDocumentContextTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  FR_ONE = "https://www.placedesarts.com/evenement/one"
  FR_TWO = "https://www.placedesarts.com/evenement/two"
  EN_ONE = "https://www.placedesarts.com/en/event/one"
  EN_TWO = "https://www.placedesarts.com/en/event/two"
  IMAGE_ONE = "https://cdn.placedesarts.com/one.jpg"
  IMAGE_TWO = "https://cdn.placedesarts.com/two.jpg"

  SITEMAP = <<~XML.freeze
    <?xml version="1.0" encoding="utf-8"?>
    <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9"
      xmlns:image="http://www.google.com/schemas/sitemap-image/1.1"
      xmlns:xhtml="http://www.w3.org/1999/xhtml">
      <url><loc>#{FR_ONE}</loc>
        <xhtml:link rel="alternate" hreflang="en-ca" href="#{EN_ONE}"/>
        <image:image><image:loc>#{IMAGE_TWO}</image:loc></image:image>
        <image:image><image:loc>#{IMAGE_ONE}</image:loc></image:image>
        <image:image><image:loc>#{IMAGE_TWO}</image:loc></image:image>
      </url>
      <url><loc>#{FR_TWO}</loc>
        <xhtml:link rel="alternate" hreflang="en-ca" href="#{EN_TWO}"/>
      </url>
    </urlset>
  XML

  def trial
    instance = BilingualAcceptance::QaTrial.allocate
    instance.instance_variable_set(:@site, Struct.new(:id).new(587))
    instance
  end

  def run_dsl(algorithm, urls: [FR_TWO, FR_ONE])
    # The initial capture belongs to the Webpage URL List. Subsequent
    # ResourceList Sources must reuse it; no second fetch is permitted.
    fetch_calls = 0
    shared = Statements::PageFetch.new(render_js: false, scrape_options: {})
    shared.call do
      fetch_calls += 1
      { status: :ok, body: SITEMAP, wringer: {}, duration_ms: 1 }
    end
    runner = Dsl::Core::AlgorithmRunner.new(url: "https://www.placedesarts.com/sitemap.xml",
      render_js: false, scrape_options: { rl_urls: urls, page_fetch: shared },
      tracer: Dsl::Tracing::NullTracer.new)
    output = runner.run(algorithm)
    assert_equal 1, fetch_calls, "Document load must reuse the existing captured sitemap"
    output
  end

  test "image key Source loads XML after RL-URL and preserves URL ordering" do
    expected = BilingualAcceptance::PrimaryKeyAudit.image_key([IMAGE_ONE, IMAGE_TWO])
    actual = run_dsl(trial.send(:image_key_dsl))
    assert_equal ["", expected], actual
  end

  test "URI Source loads namespaced publisher alternates and preserves existing English owners" do
    event_class = Struct.new(:name).new("Event")
    owners = { EN_ONE => Struct.new(:rdf_uri, :rdfs_class).new("footlight:placedesartstest-com_one", event_class),
      EN_TWO => Struct.new(:rdf_uri, :rdfs_class).new("footlight:placedesartstest-com_two", event_class) }
    Webpage.expects(:find_by).with(website_id: 587, language: "en", url: EN_TWO).returns(owners.fetch(EN_TWO))
    Webpage.expects(:find_by).with(website_id: 587, language: "en", url: EN_ONE).returns(owners.fetch(EN_ONE))
    assert_equal [owners.fetch(EN_TWO).rdf_uri, owners.fetch(EN_ONE).rdf_uri],
      run_dsl(trial.send(:identity_dsl))
  end

  test "negative pairing QA accepts held provisional acquisition without changing existing owners" do
    existing = [1, "footlight:placedesartstest-com_one", EN_ONE, "en", nil]
    new_url = FR_ONE
    acquired = [2, "urn:footlight:acquisition:587:#{Digest::SHA256.hexdigest(new_url)}", new_url, "fr", nil]
    result = trial.send(:negative_page_integrity, before: [existing], after: [existing, acquired],
      urls: [EN_ONE, new_url], holds: { new_url => "Declared language alternatives conflict" }, pending: { 2 => true })
    assert_equal true, result.fetch("existing_page_rows_preserved")
    assert_equal true, result.fetch("only_held_pages_acquired")
    assert_equal true, result.fetch("acquired_pages_provisional")
    assert_equal 1, result.fetch("acquired_page_count")
  end

  test "negative pairing QA rejects reassigned owners and prematurely resolved acquisitions" do
    existing = [1, "footlight:placedesartstest-com_one", EN_ONE, "en", nil]
    changed = [1, "footlight:placedesartstest-com_other", EN_ONE, "en", nil]
    acquired = [2, "footlight:placedesartstest-com_one", FR_ONE, "fr", nil]
    result = trial.send(:negative_page_integrity, before: [existing], after: [changed, acquired],
      urls: [EN_ONE, FR_ONE], holds: { FR_ONE => "Held for review" }, pending: { 2 => false })
    assert_equal false, result.fetch("existing_page_rows_preserved")
    assert_equal true, result.fetch("only_held_pages_acquired")
    assert_equal false, result.fetch("acquired_pages_provisional")
  end

  test "negative pairing QA rejects acquisition of a URL that was not held" do
    acquired = [2, "urn:footlight:acquisition:587:#{Digest::SHA256.hexdigest(FR_ONE)}", FR_ONE, "fr", nil]
    result = trial.send(:negative_page_integrity, before: [], after: [acquired],
      urls: [FR_ONE], holds: {}, pending: { 2 => true })
    assert_equal false, result.fetch("only_held_pages_acquired")
    assert_equal true, result.fetch("acquired_pages_provisional")
  end
end
